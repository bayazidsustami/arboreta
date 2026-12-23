-- Live City Bus Delay Tapestry Generator (Haskell)
-- Translates bus route delays and missed connections into shifting woven tapestries
-- rendered as an ANSI true-color loom in the terminal and exported to SVG.
--
-- Run with: runhaskell Tapestry.hs (requires GHC / base standard library only)

import Control.Concurrent (threadDelay)
import Data.Char (chr, ord)
import Data.List (intercalate)
import System.IO (hFlush, stdout)

-- | Live telemetry for a single city bus route.
data BusTelemetry = BusTelemetry
  { routeId          :: String
  , delayMinutes     :: Double -- Negative = early, 0 = on time, > 0 = late
  , missedConnection :: Bool   -- True if a transfer window was broken
  , headwaysPerHour  :: Int    -- Affects warp/weft cadence
  } deriving (Show, Eq)

-- | A single woven intersection (warp crossing weft) in the tapestry.
data Stitch = Stitch
  { tension  :: Double        -- [0.0 .. 1.0+] tautness derived from delay
  , hueShift :: Int           -- Degrees shifted in HSL color space on missed connection
  , glyph    :: Char          -- Tactile character representing thread pull/snap
  , rgbColor :: (Int, Int, Int)
  } deriving (Show, Eq)

type TapestryRow = [Stitch]
type Tapestry    = [TapestryRow]

-- | Deterministic pseudo-random wave generator for organic weave variation.
harmonicWave :: Int -> Int -> Double
harmonicWave row col =
  let a = sin (fromIntegral row * 0.73 + fromIntegral col * 0.41)
      b = cos (fromIntegral row * 0.19 - fromIntegral col * 0.87)
  in (a + b + 2.0) / 4.0 -- Normalized to [0.0, 1.0]

-- | Clamp a value to a closed interval.
clamp :: Ord a => a -> a -> a -> a
clamp lo hi x = max lo (min hi x)

-- | Map a route's delay (in minutes) to thread tension in [0.05, 1.0].
-- Early or on-time buses keep threads relaxed; severe delays pull threads taut.
delayToTension :: Double -> Double
delayToTension mins = clamp 0.05 1.0 (0.25 + (mins / 20.0))

-- | Convert HSL (h in [0,360), s in [0,1], l in [0,1]) to 8-bit RGB.
hslToRgb :: Double -> Double -> Double -> (Int, Int, Int)
hslToRgb hRaw s l =
  let h = hRaw - 360.0 * fromIntegral (floor (hRaw / 360.0) :: Int)
      c = (1.0 - abs (2.0 * l - 1.0)) * s
      x = c * (1.0 - abs (((h / 60.0) - 2.0 * fromIntegral (floor (h / 120.0) :: Int)) - 1.0))
      m = l - c / 2.0
      (r', g', b')
        | h < 60    = (c, x, 0)
        | h < 120   = (x, c, 0)
        | h < 180   = (0, c, x)
        | h < 240   = (0, x, c)
        | h < 300   = (x, 0, c)
        | otherwise = (c, 0, x)
      to8Bit v = round (clamp 0.0 255.0 ((v + m) * 255.0))
  in (to8Bit r', to8Bit g', to8Bit b')

-- | Base hue (degrees) assigned deterministically from route ID.
routeBaseHue :: String -> Double
routeBaseHue s =
  let total = sum (map (\c -> ord c * 31) s)
  in fromIntegral (total `mod` 360)

-- | Synthesize a single stitch from route telemetry, row index, and column index.
craftStitch :: BusTelemetry -> Int -> Int -> Stitch
craftStitch bus row col =
  let baseT      = delayToTension (delayMinutes bus)
      ripple     = (harmonicWave row col - 0.5) * 0.22
      t          = clamp 0.05 1.0 (baseT + ripple)
      -- Each missed connection shifts hue sharply and ripples across nearby columns
      shiftStep  = if missedConnection bus then 67 else 0
      echoShift  = if missedConnection bus then round (harmonicWave row col * 28.0) else 0
      hue        = routeBaseHue (routeId bus) + fromIntegral (shiftStep + echoShift) + fromIntegral row * 3.0
      -- Higher tension increases saturation; missed connections brighten the shift
      sat        = clamp 0.35 1.0 (0.45 + t * 0.5)
      lum        = if missedConnection bus then 0.60 else clamp 0.32 0.56 (0.54 - t * 0.18)
      rgb        = hslToRgb hue sat lum
      -- Choose thread glyph by tension and whether a connection snapped
      glyphChar
        | missedConnection bus && t > 0.7 = 'X'
        | missedConnection bus            = '/'
        | t > 0.82                        = '='
        | t > 0.55                        = '-'
        | t > 0.30                        = '~'
        | otherwise                       = '.'
  in Stitch
       { tension  = t
       , hueShift = shiftStep + echoShift
       , glyph    = glyphChar
       , rgbColor = rgb
       }

-- | Weave one horizontal row across all active routes.
weaveRow :: [BusTelemetry] -> Int -> TapestryRow
weaveRow buses rowIdx =
  concatMap (\(bIdx, bus) ->
    let spanCols = max 4 (min 12 (6 + headwaysPerHour bus `div` 2))
    in map (craftStitch bus rowIdx) [bIdx * 100 .. bIdx * 100 + spanCols - 1]
  ) (zip [0..] buses)

-- | Weave a full multi-row tapestry from a snapshot of route telemetry.
weaveTapestry :: Int -> [BusTelemetry] -> Tapestry
weaveTapestry numRows buses = map (weaveRow buses) [0 .. numRows - 1]

-- | Render a single stitch as an ANSI 24-bit foreground + background loom cell.
renderAnsiStitch :: Stitch -> String
renderAnsiStitch st =
  let (r, g, b) = rgbColor st
      -- Background shows thread tension as a subtle warm-to-hot under-warp
      bgR = round (20.0 + tension st * 75.0)
      bgG = round (18.0 + (1.0 - tension st) * 35.0)
      bgB = round (28.0 + fromIntegral (hueShift st `mod` 50))
      fgCode = "\ESC[38;2;" ++ show r ++ ";" ++ show g ++ ";" ++ show b ++ "m"
      bgCode = "\ESC[48;2;" ++ show bgR ++ ";" ++ show bgG ++ ";" ++ show bgB ++ "m"
  in bgCode ++ fgCode ++ [glyph st, ' '] ++ "\ESC[0m"

-- | Render the entire tapestry with a legend and route status strip.
renderTerminalTapestry :: Int -> [BusTelemetry] -> String
renderTerminalTapestry tick buses =
  let rows      = weaveTapestry 10 buses
      header    = "\ESC[1m=== CITY BUS DELAY TAPESTRY | Loom Cycle #" ++ show tick ++ " ===\ESC[0m\n"
      legend    = "Tension: . relaxed  ~ gentle  - taut  = strained  |  Missed connection: / or X (hue shift)\n"
      statusBar = intercalate "  |  " (map fmtBus buses) ++ "\n\n"
      body      = unlines (map (concatMap renderAnsiStitch) rows)
  in header ++ legend ++ statusBar ++ body
  where
    fmtBus b =
      let sign = if delayMinutes b >= 0 then "+" else ""
          conn = if missedConnection b then " [MISSED CONN]" else ""
      in routeId b ++ ": " ++ sign ++ show (round (delayMinutes b) :: Int) ++ "m" ++ conn

-- | Export a tapestry snapshot to a standalone SVG woven artwork file.
exportTapestrySvg :: FilePath -> [BusTelemetry] -> IO ()
exportTapestrySvg path buses = do
  let tap      = weaveTapestry 16 buses
      cellW    = 14
      cellH    = 14
      cols     = if null tap then 0 else length (head tap)
      rows     = length tap
      widthPx  = cols * cellW + 40
      heightPx = rows * cellH + 80
      rects    = concatMap (renderSvgRow cellW cellH) (zip [0..] tap)
      titleSvg = "<text x='20' y='28' font-family='monospace' font-size='14' fill='#f4f1ea'>Bus Delay Tapestry ("
                 ++ intercalate ", " (map (\b -> routeId b ++ " " ++ show (round (delayMinutes b) :: Int) ++ "m") buses)
                 ++ ")</text>"
      svgDoc   = unlines
        [ "<?xml version='1.0' encoding='UTF-8'?>"
        , "<svg xmlns='[http://www.w3.org/2000/svg](http://www.w3.org/2000/svg)' width='" ++ show widthPx ++ "' height='" ++ show heightPx ++ "' viewBox='0 0 " ++ show widthPx ++ " " ++ show heightPx ++ "'>"
        , "<rect width='100%' height='100%' fill='#141318'/>"
        , titleSvg
        , "<g transform='translate(20,45)'>"
        , rects
        , "</g>"
        , "</svg>"
        ]
  writeFile path svgDoc
  where
    hexByte n =
      let hi = n `div` 16
          lo = n `mod` 16
          hexDigit d = chr (if d < 10 then ord '0' + d else ord 'a' + (d - 10))
      in [hexDigit hi, hexDigit lo]
    toHex (r, g, b) = "#" ++ hexByte r ++ hexByte g ++ hexByte b
    renderSvgRow cw ch (rIdx, row) =
      concatMap (\(cIdx, st) ->
        let x = cIdx * cw
            y = rIdx * ch
            strokeW = show (0.6 + tension st * 2.4)
            colHex  = toHex (rgbColor st)
            -- Alternate warp-over-weft weave pattern
            lineSeg = if (rIdx + cIdx) `mod` 2 == 0
                        then "<line x1='" ++ show x ++ "' y1='" ++ show (y + ch `div` 2)
                             ++ "' x2='" ++ show (x + cw) ++ "' y2='" ++ show (y + ch `div` 2)
                             ++ "' stroke='" ++ colHex ++ "' stroke-width='" ++ strokeW ++ "'/>"
                        else "<line x1='" ++ show (x + cw `div` 2) ++ "' y1='" ++ show y
                             ++ "' x2='" ++ show (x + cw `div` 2) ++ "' y2='" ++ show (y + ch)
                             ++ "' stroke='" ++ colHex ++ "' stroke-width='" ++ strokeW ++ "'/>"
        in "<rect x='" ++ show x ++ "' y='" ++ show y ++ "' width='" ++ show cw ++ "' height='" ++ show ch
           ++ "' fill='#1d1b24' stroke='#2b2836' stroke-width='0.5'/>" ++ lineSeg
      ) (zip [0..] row)

-- | Evolve live city bus telemetry from one tick to the next.
stepTelemetry :: Int -> [BusTelemetry] -> [BusTelemetry]
stepTelemetry tick = map (updateOne tick)
  where
    updateOne t b =
      let wave      = sin (fromIntegral t * 0.9 + fromIntegral (length (routeId b)) * 1.3)
          nextDelay = clamp (-4.0) 25.0 (delayMinutes b + wave * 3.5)
          -- A connection is missed when a bus falls >= 7m late on harmonic beats
          missed    = nextDelay >= 7.0 && ((t + length (routeId b)) `mod` 2 == 0)
      in b { delayMinutes = nextDelay, missedConnection = missed }

-- | Sample initial city bus fleet state.
initialFleet :: [BusTelemetry]
initialFleet =
  [ BusTelemetry "R14-Oak"     1.0   False 6
  , BusTelemetry "R22-Harbor"  6.5   False 4
  , BusTelemetry "R07-Summit" 12.0   True  5
  , BusTelemetry "R51-Market" (-1.5) False 8
  , BusTelemetry "R88-River"   9.0   True  3
  ]

main :: IO ()
main = do
  let cycles = 6
  finalFleet <- runCycles 1 cycles initialFleet
  exportTapestrySvg "bus_delay_tapestry.svg" finalFleet
  putStrLn "Exported final woven tapestry to bus_delay_tapestry.svg"
  where
    runCycles :: Int -> Int -> [BusTelemetry] -> IO [BusTelemetry]
    runCycles idx maxIdx fleet
      | idx > maxIdx = pure fleet
      | otherwise    = do
          putStrLn "\ESC[2J\ESC[H"
          putStr (renderTerminalTapestry idx fleet)
          hFlush stdout
          threadDelay 650000
          let nextFleet = stepTelemetry idx fleet
          runCycles (idx + 1) maxIdx nextFleet