-- StrataPool: An execution engine modeling unread error logs as geological strata
-- and rendering shifting sediment layers as a slow-moving tide pool where ripples
-- correspond to delayed stack traces.
-- Run with: runhaskell StrataPool.hs

import Control.Concurrent (threadDelay)
import Data.Char (ord)
import Data.List (intercalate)
import System.IO (hFlush, stdout)

-- A single unread error log entry and its associated stack frames.
data ErrorLog = ErrorLog
  { logId       :: Int
  , severity    :: Int      -- Drives sediment density and compaction (1..5)
  , message     :: String
  , stackFrames :: [String] -- Each frame ripples outward over subsequent ticks
  } deriving (Show)

-- A geological stratum formed from a log entry as it settles and compacts.
data Stratum = Stratum
  { stratumDepth   :: Double   -- Deeper strata sink slowly as newer layers deposit
  , stratumDensity :: Double   -- Higher severity compresses the layer
  , sourceLog      :: ErrorLog
  } deriving (Show)

-- A single concentric ripple caused by a delayed stack frame.
data Ripple = Ripple
  { rippleOriginX :: Int
  , rippleOriginY :: Int
  , rippleRadius  :: Double
  , rippleFrame   :: String
  , rippleAge     :: Int
  } deriving (Show)

-- Engine state combining geological deposition with tide-pool wave dynamics.
data EngineState = EngineState
  { tickCount :: Int
  , tidePhase :: Double
  , strata    :: [Stratum]
  , ripples   :: [Ripple]
  } deriving (Show)

poolWidth, poolHeight :: Int
poolWidth  = 64
poolHeight = 18

-- Sample unread error logs arriving like episodic mineral/silt flows.
sampleLogs :: [ErrorLog]
sampleLogs =
  [ ErrorLog 101 2 "Timeout waiting on shard replica"
      [ "net.dial", "pool.acquire", "shard.route", "query.exec" ]
  , ErrorLog 102 4 "Checksum mismatch in cold block"
      [ "io.readBlock", "crc.verify", "strata.load", "compactor.run" ]
  , ErrorLog 103 1 "Transient retry budget exhausted"
      [ "http.client", "backoff.next", "webhook.dispatch" ]
  , ErrorLog 104 5 "Invariant violated: negative ledger reserve"
      [ "tx.validate", "reserve.debit", "ledger.commit", "settlement.tick" ]
  , ErrorLog 105 3 "Stale lease reclaimed by coordinator"
      [ "lease.renew", "epoch.fence", "worker.step" ]
  ]

initialState :: EngineState
initialState = EngineState
  { tickCount = 0
  , tidePhase = 0.0
  , strata    = []
  , ripples   = []
  }

-- Deposit a new unread error log at the top of the sediment column and spawn
-- a ripple for its top stack frame; deeper frames enter as delayed ripples.
ingestLog :: ErrorLog -> EngineState -> EngineState
ingestLog err st =
  let density  = 0.65 + fromIntegral (severity err) * 0.22
      newLayer = Stratum { stratumDepth = 0.0, stratumDensity = density, sourceLog = err }
      ox       = 8 + (logId err * 11) `mod` (poolWidth - 16)
      oy       = 3 + (logId err * 7)  `mod` (poolHeight - 6)
      initialRipples = case stackFrames err of
        []     -> []
        (f:_)  -> [ Ripple ox oy 0.4 f 0 ]
  in st { strata = newLayer : strata st
        , ripples = initialRipples ++ ripples st
        }

-- Advance one execution tick: compact/sink strata, shift tide phase, expand
-- active ripples, and trigger delayed stack-trace ripples as logs age.
stepEngine :: Maybe ErrorLog -> EngineState -> EngineState
stepEngine maybeNew st =
  let nextTick  = tickCount st + 1
      nextTide  = tidePhase st + 0.14
      sunkStrata =
        [ s { stratumDepth = stratumDepth s + (0.28 / stratumDensity s) }
        | s <- strata st
        ]
      -- Each active stratum emits a delayed stack frame at staggered intervals.
      delayedRipples =
        [ let frames  = stackFrames (sourceLog s)
              idx     = (nextTick - logId (sourceLog s)) `div` 3
              ox      = 8 + (logId (sourceLog s) * 11) `mod` (poolWidth - 16)
              oy      = 3 + (logId (sourceLog s) * 7)  `mod` (poolHeight - 6)
          in if idx > 0 && idx < length frames && (nextTick - logId (sourceLog s)) `mod` 3 == 0
               then [ Ripple ox oy 0.3 (frames !! idx) 0 ]
               else []
        | s <- sunkStrata
        ]
      grownRipples =
        [ r { rippleRadius = rippleRadius r + 0.55
            , rippleAge    = rippleAge r + 1
            }
        | r <- ripples st
        , rippleAge r < 24
        ]
      baseState = st
        { tickCount = nextTick
        , tidePhase = nextTide
        , strata    = sunkStrata
        , ripples   = delayedRipples ++ grownRipples
        }
  in maybe baseState (`ingestLog` baseState) maybeNew

-- Compute wave height and sediment influence at pool coordinate (x, y).
sampleCell :: EngineState -> Int -> Int -> Char
sampleCell st x y =
  let fx = fromIntegral x :: Double
      fy = fromIntegral y :: Double
      -- Slow tide swell across the pool
      tideWave = sin (fx * 0.13 + tidePhase st) * cos (fy * 0.27 - tidePhase st * 0.6)
      -- Sediment layer bands undulating gently with the tide
      stratumBand =
        [ let bandCenter = fromIntegral (poolHeight - 2) - stratumDepth s * 1.4
              undulation = sin (fx * 0.18 + fromIntegral (logId (sourceLog s))) * 0.65
              dist       = abs (fy - (bandCenter + undulation))
          in if dist < 0.75
               then let glyphs = " .:-=+*#%@"
                        sIdx   = min (length glyphs - 1) (severity (sourceLog s) * 2)
                    in Just (glyphs !! sIdx)
               else Nothing
        | s <- strata st
        ]
      -- Check if (x, y) sits on a ripple crest corresponding to a stack frame
      hitRipple =
        [ r
        | r <- ripples st
        , let dx   = fx - fromIntegral (rippleOriginX r)
              dy   = (fy - fromIntegral (rippleOriginY r)) * 1.65 -- aspect ratio correction
              dist = sqrt (dx * dx + dy * dy)
        , abs (dist - rippleRadius r) < 0.65
        ]
  in case hitRipple of
       (r:_) ->
         let fStr = rippleFrame r
             gIdx = rippleAge r `mod` max 1 (length fStr)
             ch   = if null fStr then '~' else fStr !! gIdx
         in if rippleAge r < 8 then ch else waveGlyph tideWave
       [] ->
         case [ g | Just g <- stratumBand ] of
           (g:_) -> g
           []    -> waveGlyph tideWave

waveGlyph :: Double -> Char
waveGlyph h
  | h >  0.55 = '~'
  | h >  0.10 = '-'
  | h > -0.35 = '.'
  | otherwise = ' '

-- Render the tide pool, active stack-trace ripples, and geological strata ledger.
renderFrame :: EngineState -> String
renderFrame st =
  let header =
        "=== STRATAPOOL ENGINE | Tick: " ++ show (tickCount st)
        ++ " | Strata: " ++ show (length (strata st))
        ++ " | Active Ripples: " ++ show (length (ripples st))
        ++ " ==="
      border = "+" ++ replicate poolWidth '-' ++ "+"
      rows =
        [ "|" ++ [ sampleCell st x y | x <- [0 .. poolWidth - 1] ] ++ "|"
        | y <- [0 .. poolHeight - 1]
        ]
      rippleLegend =
        let active = take 3 (ripples st)
            fmt r  = "[" ++ rippleFrame r ++ " r=" ++ show (round (rippleRadius r) :: Int) ++ "]"
        in "Stack Ripples : " ++ if null active then "(calm)" else unwords (map fmt active)
      strataLegend =
        let layers = take 3 (strata st)
            fmt s  = "L" ++ show (logId (sourceLog s))
                     ++ "@d" ++ show (round (stratumDepth s * 10) :: Int)
                     ++ ": " ++ take 24 (message (sourceLog s))
        in "Sediment Layer: " ++ if null layers then "(unsettled)" else intercalate " | " (map fmt layers)
  in unlines ([ "\x1b[2J\x1b[H", header, border ] ++ rows ++ [ border, rippleLegend, strataLegend ])

-- Drive the simulation, injecting new unread error logs on scheduled ticks.
runSimulation :: Int -> [ErrorLog] -> EngineState -> IO ()
runSimulation 0 _ _ = pure ()
runSimulation remainingTicks incoming st = do
  let (maybeLog, restLogs) =
        if tickCount st `mod` 4 == 0
          then case incoming of
                 (x:xs) -> (Just x, xs)
                 []     -> (Nothing, [])
          else (Nothing, incoming)
      nextSt = stepEngine maybeLog st
  putStr (renderFrame nextSt)
  hFlush stdout
  threadDelay 180000
  runSimulation (remainingTicks - 1) restLogs nextSt

main :: IO ()
main = do
  hSetBuffering stdout NoBuffering
  runSimulation 36 sampleLogs initialState
  putStrLn "\nExecution engine complete: strata compacted and ripples subsided."