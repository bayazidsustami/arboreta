#!/usr/bin/env runhaskell
-- Self-erasing cartographic plotter driven by live network latency jitter.
-- Run with: runhaskell SelfErasingCartographer.hs [target_host] [interval_ms]
-- Uses `ping` on POSIX/macOS/Windows via `System.Process` and ANSI terminal escape codes.

import Control.Concurrent (threadDelay)
import Control.Monad (forM_, when)
import Data.List (foldl')
import Data.Maybe (fromMaybe, listToMaybe)
import System.Environment (getArgs)
import System.IO (hFlush, stdout)
import System.Process (readProcessWithExitCode)
import Text.Read (readMaybe)

-- Terrain elevation grid (0.0 = abyssal sea, > 0.0 = land / elevation)
type Grid = [[Double]]

data CartoState = CartoState
  { csGrid      :: Grid
  , csPrevRtt   :: Maybe Double
  , csJitterAcc :: Double
  , csPhase     :: Double
  , csTick      :: Int
  }

gridRows, gridCols :: Int
gridRows = 28
gridCols = 76

-- Initialize an empty ocean grid
emptyGrid :: Grid
emptyGrid = replicate gridRows (replicate gridCols 0.0)

-- Parse round-trip latency (ms) from `ping` output across platforms
parseRttMs :: String -> Maybe Double
parseRttMs out = listToMaybe
  [ val
  | line <- lines out
  , token <- words line
  , Just val <- [extractMs token]
  ]
  where
    extractMs :: String -> Maybe Double
    extractMs s
      | Just rest <- stripPrefixCI "time=" s = readMaybe (takeWhile isNumDot rest)
      | Just rest <- stripPrefixCI "time<" s = readMaybe (takeWhile isNumDot rest)
      | otherwise = Nothing

    isNumDot c = (c >= '0' && c <= '9') || c == '.'

    stripPrefixCI pre str =
      let (h, t) = splitAt (length pre) str
      in if map toLowerAscii h == map toLowerAscii pre then Just t else Nothing

    toLowerAscii c
      | c >= 'A' && c <= 'Z' = toEnum (fromEnum c + 32)
      | otherwise            = c

-- Measure a single ICMP/ping sample (returns RTT in ms or fallback penalty on timeout)
measurePing :: String -> IO Double
measurePing host = do
  (code, out, _) <- readProcessWithExitCode "ping" ["-c", "1", "-W", "1", host] ""
  case code of
    ExitSuccess -> pure $ fromMaybe 120.0 (parseRttMs out)
    _           -> pure 240.0

-- Deterministic pseudo-noise field driven by phase, jitter, and coordinates
ridgeNoise :: Double -> Double -> Int -> Int -> Double
ridgeNoise phase jitter r c =
  let x = fromIntegral c / fromIntegral gridCols * 2.0 - 1.0
      y = fromIntegral r / fromIntegral gridRows * 2.0 - 1.0
      w1 = sin (x * 4.7 + phase * 1.13 + jitter * 0.05) * cos (y * 5.3 - phase * 0.87)
      w2 = sin ((x + y) * 8.1 - phase * 1.71 + jitter * 0.09) * 0.5
      w3 = cos ((x - y * 1.4) * 13.7 + phase * 2.31) * 0.25
  in w1 + w2 + w3

-- Evolve the cartographic grid:
-- High latency jitter carves/lifts new archipelagos; stable latency erodes coastlines.
stepCartography :: Double -> CartoState -> CartoState
stepCartography rtt st =
  let prev       = fromMaybe rtt (csPrevRtt st)
      delta      = abs (rtt - prev)
      -- Smooth jitter accumulator; decays when delta is small (stabilizing ping)
      jitter'    = csJitterAcc st * 0.78 + delta * 0.65
      -- Stability factor in [0, 1]: high when consecutive pings are consistent
      stability  = 1.0 / (1.0 + delta * 0.35)
      phase'     = csPhase st + 0.14 + min 1.5 (delta * 0.04)
      -- Uplift strength scales with jitter; erosion scales with stability
      uplift     = min 0.45 (jitter' * 0.035)
      erosion    = 0.015 + stability * 0.055
      nextGrid   =
        [ [ updateCell r c val
          | (c, val) <- zip [0 ..] row
          ]
        | (r, row) <- zip [0 ..] (csGrid st)
        ]
      updateCell r c val =
        let n = ridgeNoise phase' jitter' r c
            -- Gaussian-like island envelope so islands form clusters rather than uniform walls
            nx = (fromIntegral c - fromIntegral gridCols / 2.0) / (fromIntegral gridCols * 0.36)
            ny = (fromIntegral r - fromIntegral gridRows / 2.0) / (fromIntegral gridRows * 0.36)
            env = exp (-(nx * nx + ny * ny) * 0.85)
            spawn = if n * env > 0.55 then (n * env - 0.55) * uplift else 0.0
            -- Coastlines (low positive elevation) dissolve faster when ping stabilizes
            coastFactor = if val > 0.0 && val < 0.35 then 1.65 else 1.0
            eroded = max 0.0 (val - erosion * coastFactor)
        in min 1.5 (eroded + spawn)
  in CartoState
       { csGrid      = nextGrid
       , csPrevRtt   = Just rtt
       , csJitterAcc = jitter'
       , csPhase     = phase'
       , csTick      = csTick st + 1
       }

-- Map elevation to cartographic glyph + ANSI 256-color escape sequence
renderCell :: Double -> String
renderCell h
  | h <= 0.005 = "\ESC[38;5;24m~\ESC[0m"   -- deep sea
  | h <= 0.06  = "\ESC[38;5;31m·\ESC[0m"   -- dissolving shoal / shallows
  | h <= 0.18  = "\ESC[38;5;37m,\ESC[0m"   -- fragile shoreline
  | h <= 0.40  = "\ESC[38;5;222m:\ESC[0m"  -- sandy beach / coastal shelf
  | h <= 0.72  = "\ESC[38;5;71m▲\ESC[0m"   -- coastal hills
  | h <= 1.05  = "\ESC[38;5;108m#\ESC[0m"  -- highland plateau
  | otherwise  = "\ESC[38;5;231m^\ESC[0m"  -- alpine peak

-- Render full frame to terminal
renderFrame :: String -> Double -> CartoState -> String
renderFrame host rtt st =
  let jitter = csJitterAcc st
      modeLabel :: String
      modeLabel
        | jitter > 4.5 = "\ESC[38;5;214mTECTONIC SURGE (JITTER)\ESC[0m"
        | jitter > 1.5 = "\ESC[38;5;114mDRIFTING ARCHIPELAGO\ESC[0m"
        | otherwise    = "\ESC[38;5;110mCOASTAL DISSOLUTION (STABLE)\ESC[0m"
      header =
        "\ESC[H\ESC[2J"
        ++ "SELF-ERASING LATENCY CARTOGRAPHER  |  Host: " ++ host
        ++ "  |  Tick: " ++ show (csTick st) ++ "\n"
        ++ "RTT: " ++ fmt2 rtt ++ " ms  |  Jitter Acc: " ++ fmt2 jitter
        ++ "  |  State: " ++ modeLabel ++ "\n"
        ++ "+" ++ replicate gridCols '-' ++ "+\n"
      body = unlines
        [ "|" ++ concatMap renderCell row ++ "|"
        | row <- csGrid st
        ]
      footer =
        "+" ++ replicate gridCols '-' ++ "+\n"
        ++ "Legend: ~ sea  · dissolving shoal  , shore  : sand  ▲ hills  # plateau  ^ peak  (Ctrl+C to exit)"
  in header ++ body ++ footer
  where
    fmt2 x =
      let cents = round (x * 100.0) :: Int
          whole = cents `div` 100
          frac  = abs (cents `mod` 100)
          pad   = if frac < 10 then "0" else ""
      in show whole ++ "." ++ pad ++ show frac

main :: IO ()
main = do
  args <- getArgs
  let host       = fromMaybe "1.1.1.1" (listToMaybe args)
      intervalMs = fromMaybe 800 (args >>= (readMaybe . unwords . drop 1))
      initState  = CartoState emptyGrid Nothing 0.0 0.0 0

      loop st = do
        rtt <- measurePing host
        let st' = stepCartography rtt st
        putStr (renderFrame host rtt st')
        hFlush stdout
        threadDelay (intervalMs * 1000)
        loop st'

  loop initState