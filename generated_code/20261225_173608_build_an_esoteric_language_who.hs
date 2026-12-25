-- | HaikuSunset: An esoteric stack-and-tape language whose instructions are
--   English haikus (5-7-5 syllables).
--   * Line syllable counts (s1, s2, s3) shift the memory tape pointer by
--     (s1 + s2 + s3) - 17 (zero-centered around a standard 17-syllable haiku).
--   * End-word rhyme / phonetic tail matching between lines triggers stack
--     reversals:
--       - AAB / ABB / ABA (any two lines rhyme): reverses top N elements
--         where N = min 8 (max 1 (stack size)).
--       - AAA (all three lines rhyme): reverses the entire stack.
--   * Stack & tape operations are driven deterministically by haiku stress,
--     vowel cadence, and rhyme topology so valid haikus paint a sunset.

import Data.Char (isAlpha, toLower)
import Data.List (intercalate)
import Data.Map.Strict (Map)
import qualified Data.Map.Strict as M

-- | A haiku instruction consists of three lines.
data Haiku = Haiku String String String
  deriving (Show, Eq)

-- | Machine state: memory tape (Map Int Int), pointer, data stack, and output.
data VM = VM
  { tape    :: Map Int Int
  , ptr     :: Int
  , stack   :: [Int]
  , output  :: [String]
  } deriving (Show, Eq)

initialVM :: VM
initialVM = VM
  { tape   = M.singleton 0 65 -- seed cell 0 with 'A' (65)
  , ptr    = 0
  , stack  = [10, 32, 42, 35, 46, 126, 61, 45, 58, 10]
  , output = []
  }

-- | Heuristic syllable counter for English words.
countWordSyllables :: String -> Int
countWordSyllables raw =
  let w = map toLower (filter isAlpha raw)
  in if null w then 0 else max 1 (adjustSilentE w (countVowelGroups w))
  where
    isV c = c `elem` ("aeiouy" :: String)
    countVowelGroups [] = 0
    countVowelGroups [c] = if isV c then 1 else 0
    countVowelGroups (a:b:rest)
      | isV a && not (isV b) = 1 + countVowelGroups (b:rest)
      | isV a && isV b         = 1 + countVowelGroups (skipVowels rest)
      | otherwise             = countVowelGroups (b:rest)
    skipVowels [] = []
    skipVowels (x:xs) = if isV x then skipVowels xs else x:xs
    adjustSilentE str n
      | length str > 2 && last str == 'e' && not (isV (str !! (length str - 2)))
        && not (take 2 (reverse str) == "el") = max 1 (n - 1)
      | otherwise = n

-- | Count syllables across an entire line.
lineSyllables :: String -> Int
lineSyllables = sum . map countWordSyllables . words

-- | Extract a crude phonetic rhyme key from the last word of a line.
rhymeKey :: String -> String
rhymeKey line =
  let lastW = map toLower . filter isAlpha $ last ("" : words line)
      rev   = reverse lastW
      vowels = takeWhile (`notElem` ("aeiouy" :: String)) rev
      nucleus = take 2 (dropWhile (`notElem` ("aeiouy" :: String)) rev)
  in nucleus ++ vowels

-- | Reverse top K items of a stack (with K >= 2).
reverseTop :: Int -> [a] -> [a]
reverseTop k xs
  | k <= 1 || length xs < 2 = xs
  | otherwise =
      let n = min k (length xs)
          (topPart, restPart) = splitAt n xs
      in reverse topPart ++ restPart

-- | Execute a single haiku instruction against the VM.
stepHaiku :: Haiku -> VM -> VM
stepHaiku (Haiku l1 l2 l3) vm =
  let s1 = lineSyllables l1
      s2 = lineSyllables l2
      s3 = lineSyllables l3
      totalSyl = s1 + s2 + s3
      -- Syllable shift: 17 syllables is neutral (0 shift); deviations shift pointer
      shift = totalSyl - 17
      newPtr = ptr vm + shift
      curVal = M.findWithDefault 32 newPtr (tape vm)

      -- Rhyme scheme detection across the three lines
      k1 = rhymeKey l1
      k2 = rhymeKey l2
      k3 = rhymeKey l3
      r12 = not (null k1) && k1 == k2
      r23 = not (null k2) && k2 == k3
      r13 = not (null k1) && k1 == k3

      -- Stack reversal rule triggered by rhyme scheme
      stkAfterRhyme =
        if r12 && r23
          then reverse (stack vm)               -- AAA: full stack reversal
          else if r12 || r23 || r13
            then reverseTop 6 (stack vm)       -- AAB/ABB/ABA: top-6 reversal
            else stack vm

      -- Push derived glyph code & update tape using line syllable balance
      glyphCode = normalizeAscii (curVal + (s1 * 7 + s2 * 13 + s3 * 3) `mod` 95)
      stkPushed = glyphCode : stkAfterRhyme
      updatedTape = M.insert newPtr glyphCode (tape vm)

      -- Emit a row or segment when line 3 has 5 syllables and words >= 4
      emitRow =
        if s3 == 5 && length (words l3) >= 4
          then buildSunsetRow l1 l2 l3 stkPushed : output vm
          else output vm
  in vm
       { tape   = updatedTape
       , ptr    = newPtr
       , stack  = stkPushed
       , output = emitRow
       }

-- | Keep printable ASCII range (32..126) with rich sunset characters.
normalizeAscii :: Int -> Int
normalizeAscii n =
  let palette = " .:-=+*#%@"
      idx = abs n `mod` length palette
  in fromEnum (palette !! idx)

-- | Render a single horizontal band of the ASCII sunset from haiku & stack.
buildSunsetRow :: String -> String -> String -> [Int] -> String
buildSunsetRow l1 l2 l3 stk =
  let width = 44
      -- Use stack values to vary horizon sun arc, rays, clouds, and water reflection
      seed = sum (take 8 stk) + length l1 + length l2 * 2 + length l3 * 3
      rowIdx = seed `mod` 14
      mid = width `div` 2
      sunRadius = max 1 (6 - abs (rowIdx - 4))
      horizonRow = 7
      cellAt x
        | rowIdx < horizonRow =
            let dy = abs (rowIdx - 4)
                dx = abs (x - mid)
                distSq = dx * dx + dy * dy * 2
            in if distSq <= sunRadius * sunRadius
                 then '@'
                 else if distSq <= (sunRadius + 3) * (sunRadius + 3)
                   then '*'
                   else if (x + rowIdx * 3 + seed) `mod` 11 == 0 && rowIdx < 6
                     then '.'
                     else ' '
        | rowIdx == horizonRow =
            if abs (x - mid) <= 10 then '=' else '-'
        | otherwise =
            -- Rippled sunset reflection over water below the horizon
            let ripple = abs (x - mid) + ((rowIdx - horizonRow) * 2)
                wave = (x * 3 + rowIdx * 7 + seed) `mod` 9
            in if ripple <= 9 && wave < 5
                 then '~'
                 else if wave == 0 then '.' else ' '
  in map cellAt [0 .. width - 1]

-- | Program written strictly as valid 5-7-5 English haikus painting a sunset.
sunsetProgram :: [Haiku]
sunsetProgram =
  [ Haiku
      "Gold sinks in the west"     -- 5
      "Crimson clouds drift slow and low" -- 7
      "Night begins to fall"        -- 5
  , Haiku
      "Amber light fades out"      -- 5
      "Warmth still lingers on the ridge" -- 7
      "Stars wake one by one"       -- 5
  , Haiku
      "Soft dusk veils the sky"    -- 5
      "Violet shadows stretch so far" -- 7
      "Stillness claims the day"    -- 5
  , Haiku
      "Sun dips past the hill"     -- 5
      "Fire glows on quiet waves"   -- 7
      "Darkness takes the shore"    -- 5
  , Haiku
      "Red sky meets the sea"      -- 5
      "Golden ripples dance and gleam" -- 7
      "Tide rolls in to rest"       -- 5
  , Haiku
      "Pale moon starts to rise"     -- 5
      "Breezes cool the fading glow" -- 7
      "Daylight slips away"         -- 5
  ]

-- | Execute the full HaikuSunset program and return rendered lines.
runSunset :: [Haiku] -> String
runSunset prog =
  let finalVM = foldl (flip stepHaiku) initialVM prog
      banner =
        [ "============================================"
        , "        HAIKU-SUNSET ASCII CANVAS           "
        , "============================================"
        ]
      footer =
        [ "============================================"
        , "  Haikus executed: " ++ show (length prog)
            ++ " | Final ptr: " ++ show (ptr finalVM)
            ++ " | Stack depth: " ++ show (length (stack finalVM))
        , "============================================"
        ]
  in unlines (banner ++ reverse (output finalVM) ++ footer)

main :: IO ()
main = putStrLn (runSunset sunsetProgram)