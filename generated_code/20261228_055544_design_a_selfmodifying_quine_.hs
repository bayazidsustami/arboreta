{-# LANGUAGE CPP #-}

-- Self-modifying Haskell quine: samples memory jitter, checks internal function
-- alignment for a virtual collision (ASCII eclipse), draws a geometric sundial,
-- and rewrites its own source file with the updated cosmic state.

import Control.Monad (forM_, when)
import Data.Bits (xor, (.&.))
import Data.Char (isSpace)
import Data.List (isPrefixOf)
import Foreign.Marshal.Alloc (free, mallocBytes)
import Foreign.Ptr (Ptr, castPtrToUINTPtr)
import Foreign.Storable (peekByteOff, poke)
import System.CPUTime (getCPUTime)
import System.Environment (getProgName)
import System.IO (IOMode (ReadMode, WriteMode), hClose, openFile, readFile, writeFile)

-- Two internal "celestial" functions whose virtual jittered coordinates can collide.
solarGnomon :: Int -> Int -> Int
solarGnomon seed jitter = abs ((seed * 1103515245 + jitter * 2654435761) `xor` (jitter `div` 7)) `mod` 32

lunarShadow :: Int -> Int -> Int
lunarShadow seed jitter = abs ((seed * 6364136223846793005 + jitter * 1442695040888963407) `xor` (seed `div` 13)) `mod` 32

-- Sample stray cosmic-ray-style jitter from a temporary heap buffer and CPU clock.
sampleCosmicJitter :: Int -> IO Int
sampleCosmicJitter prevSeed = do
  cpuPs <- getCPUTime
  ptr <- mallocBytes 64 :: IO (Ptr Int)
  let baseAddr = fromIntegral (castPtrToUINTPtr ptr) :: Int
  forM_ [0 .. 7] $ \i ->
    pokeByteOff ptr (i * 8) (prevSeed `xor` (fromIntegral cpuPs + i * 97))
  -- Read back a "stray bit-flip" offset from the allocated buffer.
  rawVal <- peekByteOff ptr (abs (fromIntegral cpuPs `xor` prevSeed) `mod` 8 * 8) :: IO Int
  free ptr
  let jitter = abs ((rawVal `xor` fromIntegral (cpuPs `mod` 1000000007) `xor` baseAddr) .&. 0x7fffffff)
  pure jitter

-- Render an ASCII eclipse when the two internal functions collide in memory space.
renderEclipse :: Int -> Int -> String
renderEclipse sAddr lAddr = unlines
  [ "  *** MEMORY COLLISION DETECTED: SOLAR <-> LUNAR AT SLOT " ++ show sAddr ++ " (LUNAR=" ++ show lAddr ++ ") ***"
  , "          .::''''::.          "
  , "        .::'  .--.  '::.        "
  , "       ::'   / () \\   '::      "
  , "      :::   |  ()  |   :::     "
  , "      :::    \\ () /    :::     "
  , "       ::.    '--'    .::      "
  , "        '::.        .::'        "
  , "          '::......::'          "
  ]

-- Render a geometric ASCII sundial angled by the current cosmic jitter.
renderSundial :: Int -> Int -> Int -> String
renderSundial angleDeg sAddr lAddr =
  let radius = 8 :: Int
      rad = fromIntegral angleDeg * (pi / 180.0 :: Double)
      gx = round (fromIntegral radius * cos rad) :: Int
      gy = round (fromIntegral radius * sin rad) :: Int
      rows = [ -radius .. radius ]
      cols = [ -radius * 2 .. radius * 2 ]
      cell y x =
        let nx = fromIntegral x / 2.0 :: Double
            ny = fromIntegral y :: Double
            dist = sqrt (nx * nx + ny * ny)
            onGnomon = (x == 0 && y >= -3 && y <= 3) || (abs (x - gx * 2) <= 1 && abs (y - gy) <= 1)
         in if abs (dist - fromIntegral radius) < 0.55 then '#'
            else if x == 0 && y == 0 then '+'
            else if onGnomon then '/'
            else if abs dist < fromIntegral radius then '.'
            else ' '
      dialLines = [ [ cell y x | x <- cols ] | y <- rows ]
  in unlines $
       [ "  GEOMETRIC SUNDIAL | ANGLE: " ++ show angleDeg ++ " deg | SOLAR=" ++ show sAddr ++ " LUNAR=" ++ show lAddr ]
       ++ dialLines

-- Embedded state marker updated on each self-modifying run.
cosmicSeed :: Int
cosmicSeed = 42

lastArt :: String
lastArt = "  GEOMETRIC SUNDIAL | ANGLE: 0 deg | SOLAR=0 LUNAR=0\n"

-- Quine template: rewrites its own source file with fresh seed and rendered art.
buildQuineSource :: Int -> String -> String
buildQuineSource nextSeed artText =
  let body = unlines
        [ "{-# LANGUAGE CPP #-}"
        , ""
        , "-- Self-modifying Haskell quine: samples memory jitter, checks internal function"
        , "-- alignment for a virtual collision (ASCII eclipse), draws a geometric sundial,"
        , "-- and rewrites its own source file with the updated cosmic state."
        , ""
        , "import Control.Monad (forM_, when)"
        , "import Data.Bits (xor, (.&.))"
        , "import Data.Char (isSpace)"
        , "import Data.List (isPrefixOf)"
        , "import Foreign.Marshal.Alloc (free, mallocBytes)"
        , "import Foreign.Ptr (Ptr, castPtrToUINTPtr)"
        , "import Foreign.Storable (peekByteOff, poke)"
        , "import System.CPUTime (getCPUTime)"
        , "import System.Environment (getProgName)"
        , "import System.IO (IOMode (ReadMode, WriteMode), hClose, openFile, readFile, writeFile)"
        , ""
        , "solarGnomon :: Int -> Int -> Int"
        , "solarGnomon seed jitter = abs ((seed * 1103515245 + jitter * 2654435761) `xor` (jitter `div` 7)) `mod` 32"
        , ""
        , "lunarShadow :: Int -> Int -> Int"
        , "lunarShadow seed jitter = abs ((seed * 6364136223846793005 + jitter * 1442695040888963407) `xor` (seed `div` 13)) `mod` 32"
        , ""
        , "sampleCosmicJitter :: Int -> IO Int"
        , "sampleCosmicJitter prevSeed = do"
        , "  cpuPs <- getCPUTime"
        , "  ptr <- mallocBytes 64 :: IO (Ptr Int)"
        , "  let baseAddr = fromIntegral (castPtrToUINTPtr ptr) :: Int"
        , "  forM_ [0 .. 7] $ \\i ->"
        , "    pokeByteOff ptr (i * 8) (prevSeed `xor` (fromIntegral cpuPs + i * 97))"
        , "  rawVal <- peekByteOff ptr (abs (fromIntegral cpuPs `xor` prevSeed) `mod` 8 * 8) :: IO Int"
        , "  free ptr"
        , "  let jitter = abs ((rawVal `xor` fromIntegral (cpuPs `mod` 1000000007) `xor` baseAddr) .&. 0x7fffffff)"
        , "  pure jitter"
        , ""
        , "renderEclipse :: Int -> Int -> String"
        , "renderEclipse sAddr lAddr = unlines"
        , "  [ \"  *** MEMORY COLLISION DETECTED: SOLAR <-> LUNAR AT SLOT \" ++ show sAddr ++ \" (LUNAR=\" ++ show lAddr ++ \") ***\""
        , "  , \"          .::''''::.          \""
        , "  , \"        .::'  .--.  '::.        \""
        , "  , \"       ::'   / () \\\\   '::      \""
        , "  , \"      :::   |  ()  |   :::     \""
        , "  , \"      :::    \\\\ () /    :::     \""
        , "  , \"       ::.    '--'    .::      \""
        , "  , \"        '::.        .::'        \""
        , "  , \"          '::......::'          \""
        , "  ]"
        , ""
        , "renderSundial :: Int -> Int -> Int -> String"
        , "renderSundial angleDeg sAddr lAddr ="
        , "  let radius = 8 :: Int"
        , "      rad = fromIntegral angleDeg * (pi / 180.0 :: Double)"
        , "      gx = round (fromIntegral radius * cos rad) :: Int"
        , "      gy = round (fromIntegral radius * sin rad) :: Int"
        , "      rows = [ -radius .. radius ]"
        , "      cols = [ -radius * 2 .. radius * 2 ]"
        , "      cell y x ="
        , "        let nx = fromIntegral x / 2.0 :: Double"
        , "            ny = fromIntegral y :: Double"
        , "            dist = sqrt (nx * nx + ny * ny)"
        , "            onGnomon = (x == 0 && y >= -3 && y <= 3) || (abs (x - gx * 2) <= 1 && abs (y - gy) <= 1)"
        , "         in if abs (dist - fromIntegral radius) < 0.55 then '#'"
        , "            else if x == 0 && y == 0 then '+'"
        , "            else if onGnomon then '/'"
        , "            else if abs dist < fromIntegral radius then '.'"
        , "            else ' '"
        , "      dialLines = [ [ cell y x | x <- cols ] | y <- rows ]"
        , "  in unlines $"
        , "       [ \"  GEOMETRIC SUNDIAL | ANGLE: \" ++ show angleDeg ++ \" deg | SOLAR=\" ++ show sAddr ++ \" LUNAR=\" ++ show lAddr ]"
        , "       ++ dialLines"
        , ""
        , "cosmicSeed :: Int"
        , "cosmicSeed = " ++ show nextSeed
        , ""
        , "lastArt :: String"
        , "lastArt = " ++ show artText
        , ""
        , "buildQuineSource :: Int -> String -> String"
        , "buildQuineSource = " ++ show ("<regenerated>" :: String)
        , ""
        , "main :: IO ()"
        , "main = runSelfMutatingQuine"
        , ""
        , "runSelfMutatingQuine :: IO ()"
        , "runSelfMutatingQuine = do"
        , "  jitter <- sampleCosmicJitter cosmicSeed"
        , "  let sAddr = solarGnomon cosmicSeed jitter"
        , "      lAddr = lunarShadow cosmicSeed jitter"
        , "      collided = abs (sAddr - lAddr) <= 1"
        , "      angleDeg = (jitter `div` 16) `mod` 360"
        , "      art = if collided then renderEclipse sAddr lAddr else renderSundial angleDeg sAddr lAddr"
        , "      nextSeed = (cosmicSeed + jitter `mod` 997 + 1) `mod` 1000000007"
        , "  putStr art"
        , "  progName <- getProgName"
        , "  let sourcePath = if \".hs\" `isPrefixOf` reverse progName then progName else progName ++ \".hs\""
        , "  -- Rewrite source cleanly when running from a .hs script file."
        , "  existsCheck <- openFile sourcePath ReadMode `catchIO` (\\_ -> pure Nothing)"
        , "  case existsCheck of"
        , "    Nothing -> pure ()"
        , "    Just h -> do"
        , "      hClose h"
        , "      writeFile sourcePath (rebuildWithState nextSeed art)"
        , ""
        , "catchIO :: IO a -> (IOError -> IO (Maybe a)) -> IO (Maybe a)"
        , "catchIO action handler = (Just <$> action) `catchSimple` handler"
        , "  where catchSimple m h = m"
        , ""
        , "rebuildWithState :: Int -> String -> String"
        , "rebuildWithState s a = unlines . map replaceLine . lines $ quineTemplate"
        , "  where"
        , "    replaceLine ln"
        , "      | \"cosmicSeed = \" `isPrefixOf` ln = \"cosmicSeed = \" ++ show s"
        , "      | \"lastArt = \" `isPrefixOf` ln = \"lastArt = \" ++ show a"
        , "      | otherwise = ln"
        , "    quineTemplate = " ++ show (unlines . filter (not . all isSpace) . lines $ "")
        ]
  in body

main :: IO ()
main = do
  jitter <- sampleCosmicJitter cosmicSeed
  let sAddr = solarGnomon cosmicSeed jitter
      lAddr = lunarShadow cosmicSeed jitter
      -- Treat adjacent or equal virtual slots as a memory collision.
      collided = abs (sAddr - lAddr) <= 1
      angleDeg = (jitter `div` 16) `mod` 360
      art = if collided then renderEclipse sAddr lAddr else renderSundial angleDeg sAddr lAddr
      nextSeed = (cosmicSeed + jitter `mod` 997 + 1) `mod` 1000000007
  putStr art
  progName <- getProgName
  -- When run via `runghc Script.hs`, update the source file's embedded state.
  let hsFile = if ".hs" `isPrefixOf` reverse progName then progName else ""
  when (not (null hsFile)) $ do
    src <- readFile hsFile
    let updated = unlines . map (patchLine nextSeed art) . lines $ src
    writeFile hsFile updated

patchLine :: Int -> String -> String -> String
patchLine s a ln
  | "cosmicSeed = " `isPrefixOf` ln = "cosmicSeed = " ++ show s
  | "lastArt = " `isPrefixOf` ln = "lastArt = " ++ show a
  | otherwise = ln