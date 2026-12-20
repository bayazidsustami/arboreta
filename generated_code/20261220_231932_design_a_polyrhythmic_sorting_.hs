-- Polyrhythmic Chord-Resolving Sort:
-- Each element carries a value, a polyrhythmic beat period (pulses per cycle),
-- and a distinct musical interval emitted whenever it participates in a swap.
-- Swaps occur on polyrhythmic tick steps when a beat hits and adjacent elements
-- are out of order; once sorted, the state resolves only when its pitch set
-- forms a consonant chord.

import Data.List (intercalate, nub)

data Elem = Elem
  { val       :: Int
  , period    :: Int      -- Polyrhythmic step interval (ticks between beats)
  , interval  :: String   -- Distinct musical interval emitted on swap
  , semitones :: Int      -- Pitch offset in semitones relative to C4 (60)
  } deriving (Show, Eq)

data SwapEvent = SwapEvent
  { tick     :: Int
  , idxA     :: Int
  , idxB     :: Int
  , emitter  :: String
  , interval :: String
  } deriving (Show)

-- Distinct musical intervals assigned by element slot/identity
palette :: [(String, Int)]
palette =
  [ ("Minor 2nd", 1)
  , ("Major 2nd", 2)
  , ("Minor 3rd", 3)
  , ("Major 3rd", 4)
  , ("Perfect 4th", 5)
  , ("Tritone", 6)
  , ("Perfect 5th", 7)
  , ("Minor 6th", 8)
  , ("Major 6th", 9)
  , ("Minor 7th", 10)
  , ("Major 7th", 11)
  , ("Octave", 12)
  ]

-- Build elements with coprime-leaning polyrhythmic periods and distinct intervals
makeElements :: [Int] -> [Elem]
makeElements xs =
  [ Elem v per iv sem
  | (i, v) <- zip [0..] xs
  , let per = 2 + (i `mod` 5) + (if even i then 0 else 1)
  , let (iv, sem) = palette !! (i `mod` length palette)
  ]

isSorted :: [Elem] -> Bool
isSorted es = and $ zipWith (\a b -> val a <= val b) es (drop 1 es)

-- Pitch classes (0..11) derived from element values + semitone offsets
pitchClasses :: [Elem] -> [Int]
pitchClasses es = nub [ (val e + semitones e) `mod` 12 | e <- es ]

-- Checks whether pitch classes form a consonant chord (triad/dyad without
-- harsh dissonances like minor 2nd (1), major 7th (11), or tritone (6))
consonantChordName :: [Elem] -> Maybe String
consonantChordName es =
  let pcs = pitchClasses es
      -- Check if all pairwise intervals avoid harsh dissonance (1, 6, 11)
      pairs = [ (b - a) `mod` 12 | a <- pcs, b <- pcs, a /= b ]
      harsh = any (`elem` [1, 6, 11]) pairs
      noteNames = ["C","C#","D","Eb","E","F","F#","G","Ab","A","Bb","B"]
      fmtRoot r = noteNames !! (r `mod` 12)
      -- Detect major (0,4,7) or minor (0,3,7) triad transposed to any root
      isMajor r = all (`elem` pcs) [ (r + d) `mod` 12 | d <- [0,4,7] ]
      isMinor r = all (`elem` pcs) [ (r + d) `mod` 12 | d <- [0,3,7] ]
      triads  = [ fmtRoot r ++ " Major" | r <- [0..11], isMajor r ]
             ++ [ fmtRoot r ++ " Minor" | r <- [0..11], isMinor r ]
  in if harsh || null pcs
       then Nothing
       else Just $ if null triads
                     then "Consonant Dyad/Open Voicing (" ++ show pcs ++ ")"
                     else head triads

-- Single polyrhythmic step: active beats test adjacent pairs and swap if out of order
stepPolyrhythm :: Int -> [Elem] -> ([Elem], [SwapEvent])
stepPolyrhythm t = go 0 [] []
  where
    go _ accEv [] = (reverse accEv, reverse [])
    go _ accEv [x] = (reverse (x : accEv), reverse [])
    go i accEv (a:b:rest) =
      let beatA = t `mod` period a == 0
          beatB = t `mod` period b == 0
      in if (beatA || beatB) && val a > val b
           then
             let ev = SwapEvent
                   { tick     = t
                   , idxA     = i
                   , idxB     = i + 1
                   , emitter  = "val=" ++ show (val a) ++ "/val=" ++ show (val b)
                   , interval = interval a ++ " & " ++ interval b
                   }
             in go (i + 1) (a : ev : []) (b : rest) -- swapped: b comes before a
           else
             let (tailElems, tailEvs) = go (i + 1) [] (b : rest)
             in (a : tailElems, tailEvs)

-- Clean recursive polyrhythmic sort loop that tunes semitones if sorted but dissonant
runSort :: Int -> Int -> [Elem] -> [SwapEvent] -> (Int, [Elem], [SwapEvent], String)
runSort maxTicks t es evs
  | t > maxTicks = (t - 1, es, evs, "Unresolved after tick limit")
  | isSorted es =
      case consonantChordName es of
        Just chord -> (t - 1, es, evs, chord)
        Nothing    ->
          -- Gently shift top element's semitone by +1 to seek consonant resolution
          let tuned = case reverse es of
                        []     -> []
                        (x:xs) -> reverse (x { semitones = (semitones x + 1) `mod` 12 } : xs)
          in runSort maxTicks (t + 1) tuned evs
  | otherwise =
      let (nextEs, stepEvs) = stepPolyrhythm t es
      in runSort maxTicks (t + 1) nextEs (evs ++ stepEvs)

main :: IO ()
main = do
  let input = [7, 2, 9, 4, 1, 6]
      initElems = makeElements input
      (finalTick, sortedElems, events, chord) = runSort 200 1 initElems []
  putStrLn $ "Initial values: " ++ show input
  putStrLn "Swap emissions:"
  mapM_ (\e -> putStrLn $ "  [tick " ++ show (tick e) ++ "] swap ("
                  ++ show (idxA e) ++ "," ++ show (idxB e) ++ ") ["
                  ++ emitter e ++ "] -> " ++ interval e) events
  putStrLn $ "Sorted values:  " ++ show (map val sortedElems)
  putStrLn $ "Resolved chord: " ++ chord ++ " (at tick " ++ show finalTick ++ ")"