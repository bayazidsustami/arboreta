-- LETHE: An esoteric language where memory cells store decaying memories.
-- Each cell holds a value (0..255), a memory strength (0.0..1.0), and a decay rate.
-- Every instruction step decays all cells; reading or reinforcing a cell slows its fade,
-- while unvisited cells drift toward silence (0) and eventual oblivion.
--
-- Opcodes (single-character mnemonics):
--   '>' : move pointer right (wraps around tape)
--   '<' : move pointer left (wraps around tape)
--   '+' : stir memory (+17, wrapping) and refresh strength
--   '-' : dim memory (-13, wrapping) and slightly accelerate decay
--   '*' : echo neighbor's value into current cell, blending strengths
--   '~' : linger (extra decay tick across the whole tape)
--   '!' : imprint a vivid baseline mood into current cell (strength = 1.0)
--   '[' : jump past matching ']' if current cell's effective energy is low
--   ']' : jump back to matching '[' if current cell's effective energy is vivid
--   '.' : weave current cell's mood glyph into the tapestry

import qualified Data.Map.Strict as M
import Data.Char (chr)
import Data.Bits ((.&.))

data Cell = Cell
  { val      :: !Int
  , strength :: !Double
  , decay    :: !Double
  } deriving (Show)

data VM = VM
  { tape     :: !(M.Map Int Cell)
  , ptr      :: !Int
  , pc       :: !Int
  , steps    :: !Int
  , tapestry :: [String]
  , lineBuf  :: String
  } deriving (Show)

tapeSize :: Int
tapeSize = 24

freshCell :: Int -> Cell
freshCell v = Cell { val = v .&. 255, strength = 0.25, decay = 0.035 }

getCell :: VM -> Int -> Cell
getCell vm idx = M.findWithDefault (freshCell 0) (idx `mod` tapeSize) (tape vm)

setCell :: VM -> Int -> Cell -> VM
setCell vm idx c = vm { tape = M.insert (idx `mod` tapeSize) c (tape vm) }

-- Decay every cell slightly on each execution tick; cells with strength <= 0 forget their value.
decayAll :: Double -> VM -> VM
decayAll factor vm = vm { tape = M.map tickCell (tape vm) }
  where
    tickCell c =
      let s' = max 0.0 (strength c - decay c * factor)
          v' = if s' <= 0.005 then 0 else val c
      in c { val = v', strength = s' }

-- Map a cell's decaying value and remaining strength into a tactile mood glyph.
moodGlyph :: Cell -> Char
moodGlyph c
  | strength c < 0.04 || val c == 0 = '·' -- forgotten / quiet air
  | otherwise =
      let palette = ".:-=+*#%@~"
          -- Blend pitch-shifted value with vividness so fading memories look ghostlier
          vividIdx = floor (fromIntegral (val c) / 256.0 * fromIntegral (length palette - 1) * min 1.0 (strength c * 1.35)) :: Int
          clamped  = max 0 (min (length palette - 1) vividIdx)
      in palette !! clamped

findMatching :: String -> Int -> Int -> Int -> Maybe Int
findMatching prog start dir openCh closeCh = go (start + dir) (1 :: Int)
  where
    go idx depth
      | idx < 0 || idx >= length prog = Nothing
      | otherwise =
          let ch = prog !! idx
              depth' = depth + (if ch == openCh then 1 else 0) - (if ch == closeCh then 1 else 0)
          in if depth' == 0 then Just idx else go (idx + dir) depth'

stepVM :: String -> VM -> Maybe VM
stepVM prog vm
  | pc vm < 0 || pc vm >= length prog = Nothing
  | steps vm > 4000 = Nothing
  | otherwise =
      let vmDecayed = decayAll 1.0 vm
          op        = prog !! pc vm
          p         = ptr vm
          cur       = getCell vmDecayed p
          nextPC    = pc vm + 1
          vm'       = vmDecayed { pc = nextPC, steps = steps vm + 1 }
      in Just $ case op of
        '>' -> vm' { ptr = (p + 1) `mod` tapeSize }
        '<' -> vm' { ptr = (p - 1 + tapeSize) `mod` tapeSize }
        '+' ->
          let v' = (val cur + 17) .&. 255
              s' = min 1.0 (strength cur + 0.30)
              d' = max 0.015 (decay cur * 0.92)
          in setCell vm' p (Cell v' s' d')
        '-' ->
          let v' = (val cur - 13 + 256) .&. 255
              s' = max 0.0 (strength cur - 0.14)
              d' = min 0.12 (decay cur * 1.15)
          in setCell vm' p (Cell v' s' d')
        '*' ->
          let prev = getCell vm' (p - 1)
              v'   = ((val cur + val prev) `div` 2) .&. 255
              s'   = min 1.0 ((strength cur + strength prev) * 0.65)
          in setCell vm' p (Cell v' s' (decay cur))
        '~' -> decayAll 2.2 vm'
        '!' -> setCell vm' p (Cell ((val cur + 73) .&. 255) 1.0 0.025)
        '[' ->
          if strength cur < 0.18 || val cur == 0
            then case findMatching prog (pc vm) 1 '[' ']' of
                   Just j  -> vm' { pc = j + 1 }
                   Nothing -> vm'
            else vm'
        ']' ->
          if strength cur >= 0.18 && val cur /= 0
            then case findMatching prog (pc vm) (-1) '[' ']' of
                   Just j  -> vm' { pc = j + 1 }
                   Nothing -> vm'
            else vm'
        '.' ->
          let glyph = moodGlyph cur
              buf'  = lineBuf vm' ++ [glyph]
          in if length buf' >= tapeSize
               then vm' { tapestry = tapestry vm' ++ [buf'], lineBuf = "" }
               else vm' { lineBuf = buf' }
        _   -> vm'

runLethe :: String -> VM
runLethe prog = go initialVM
  where
    initialVM = VM
      { tape     = M.empty
      , ptr      = 0
      , pc       = 0
      , steps    = 0
      , tapestry = []
      , lineBuf  = ""
      }
    go vm = case stepVM prog vm of
      Just vmNext -> go vmNext
      Nothing     ->
        if null (lineBuf vm)
          then vm
          else vm { tapestry = tapestry vm ++ [lineBuf vm], lineBuf = "" }

-- A program that ignites fleeting moods, echoes adjacent memories across the tape,
-- lets some fade into quiet dots while reviving others, and weaves rows of the tapestry.
moodTapestryProgram :: String
moodTapestryProgram = concat
  [ "![>+!*>-!+*[.+>]]"
  , "~~~~"
  , ">![++*--.+>*~.+>]"
  , "~~<*+![.+>*.-.+>]"
  , "~~~~~~"
  , "![+*~.+>*.-.+>*~.+>]"
  ]

main :: IO ()
main = do
  let result = runLethe moodTapestryProgram
      moods  = ["dawn-spark", "amber-drift", "velvet-hush", "silver-echo", "fading-ember"]
  putStrLn "=== LETHE: Tapestry of Fleeting Moods ==="
  mapM_ (\(i, row) ->
    putStrLn $ "Phase " ++ show (i :: Int) ++ " (" ++ moods !! (i `mod` length moods) ++ "):  " ++ row
    ) (zip [1..] (tapestry result))
  putStrLn $ "\nTotal ticks elapsed: " ++ show (steps result)
  putStrLn $ "Surviving memories in tape: " ++ show (M.size (M.filter (\c -> strength c >= 0.04 && val c /= 0) (tape result))) ++ " / " ++ show tapeSize
  -- Demonstrate explicit character usage if needed for diagnostics
  let _ = chr 65
  return ()