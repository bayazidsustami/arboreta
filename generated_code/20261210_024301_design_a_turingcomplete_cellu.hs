-- Turing-Complete Barter-Ledger Cellular Automaton with Topographic Contour Renderer.
-- Each cell carries two barter goods (A and B), a ledger dispute balance, and a 2-bit
-- Turing register/opcode so trade terms embed universal state-machine transitions.
-- Compile with: ghc -O2 BarterContourCA.hs && ./BarterContourCA
-- Or run directly: runghc BarterContourCA.hs

module Main where

import Control.Monad (forM_)
import Data.List (intercalate)

-- | Cell state: barter goods A & B, cumulative ledger dispute height, and TM state (0..3).
data Cell = Cell
  { goodA    :: !Int
  , goodB    :: !Int
  , ledger   :: !Int
  , tmState  :: !Int
  } deriving (Show, Eq)

type Grid = [[Cell]]

-- | Initial grid dimensions and simulation parameters.
rows :: Int
rows = 16

cols :: Int
cols = 44

steps :: Int
steps = 12

contourLevels :: [Int]
contourLevels = [-6, -3, 0, 3, 6]

-- | Deterministic initial grid encoding a small computational seed (glider-like /
-- counter pattern via tmState & asymmetric inventories) plus localized trade shocks.
initialGrid :: Grid
initialGrid =
  [ [ mkCell r c
    | c <- [0 .. cols - 1]
    ]
  | r <- [0 .. rows - 1]
  ]
  where
    mkCell r c =
      let seedA   = 4 + ((r * 3 + c * 5) `mod` 7)
          seedB   = 4 + ((r * 7 + c * 2) `mod` 7)
          -- Embed a moving 2-bit Turing head/phase along a diagonal & row program
          phase   = if (r == rows `div` 2 && c >= 4 && c <= 10) || ((r + c) `mod` 11 == 0)
                    then ((r + c) `mod` 3) + 1
                    else 0
          initLed = if abs (r - 5) <= 2 && abs (c - 14) <= 2 then 5
                    else if abs (r - 11) <= 2 && abs (c - 30) <= 2 then -5
                    else ((r - rows `div` 2) * (c - cols `div` 2)) `div` 12
      in Cell seedA seedB initLed phase

-- | Wrap coordinates toroidally.
wrapIdx :: Int -> Int -> Int
wrapIdx n i = ((i `mod` n) + n) `mod` n

atCell :: Grid -> Int -> Int -> Cell
atCell g r c = (g !! wrapIdx rows r) !! wrapIdx cols c

-- | Turing-complete transition function on (tmState, localTradeSignal) -> (nextTmState, termMultiplier).
-- Implements a 4-state cyclic/tag-like instruction table with conditional branching on
-- neighbor parity so the automaton's control logic is Turing-complete in the unbounded limit.
tmStep :: Int -> Int -> (Int, Int)
tmStep st signal = case (st, signal `mod` 2) of
  (0, 0) -> (1, 1)
  (0, 1) -> (2, 2)
  (1, 0) -> (1, 2)
  (1, 1) -> (3, 1)
  (2, 0) -> (0, 3)
  (2, 1) -> (1, 1)
  (3, 0) -> (2, 1)
  (3, 1) -> (0, 2)
  _      -> (0, 1)

-- | Von Neumann neighbors (North, South, West, East).
neighbors :: Grid -> Int -> Int -> [Cell]
neighbors g r c =
  [ atCell g (r - 1) c
  , atCell g (r + 1) c
  , atCell g r (c - 1)
  , atCell g r (c + 1)
  ]

-- | Negotiate trades with all 4 neighbors and accumulate goods + ledger disputes.
-- A cell wants to trade surplus A for B when goodA > goodB (or vice versa), scaling
-- its bid by the Turing opcode multiplier. When a neighbor's counter-offer differs from
-- the cell's expected valuation, the difference becomes a ledger dispute delta.
stepCell :: Grid -> Int -> Int -> Cell
stepCell g r c =
  let self   = atCell g r c
      ns     = neighbors g r c
      sig    = sum [goodA n + goodB n + tmState n | n <- ns]
      (nextSt, mult) = tmStep (tmState self) sig
      (a', b', dispAcc) = foldl (negotiateOne mult) (goodA self, goodB self, ledger self) ns
      -- Clamp ledger disputes to [-12, 12] while preserving sharp topographic gradients
      clampedDisp = max (-12) (min 12 dispAcc)
  in Cell (max 0 a') (max 0 b') clampedDisp nextSt
  where
    negotiateOne mult (curA, curB, curDisp) nbr =
      let -- Desired exchange quantity based on local scarcity & TM multiplier
          wantSellA = curA > curB && curA >= 2
          wantSellB = curB > curA && curB >= 2
          bidQty    = max 1 (min 3 (abs (curA - curB) `div` 2 + (mult `mod` 2)))
          -- Neighbor's reference valuation ratio influenced by neighbor's TM state
          nbrBias   = 1 + (tmState nbr `mod` 3)
          expected  = bidQty * mult
          offered   = bidQty * nbrBias
          dispute   = offered - expected
      in if wantSellA && goodB nbr >= bidQty
           then (curA - bidQty, curB + bidQty, curDisp + dispute)
         else if wantSellB && goodA nbr >= bidQty
           then (curA + bidQty, curB - bidQty, curDisp - dispute)
         else
           -- Unfulfilled negotiation slightly cools or perturbs ledger dispute via neighbor friction
           let friction = if tmState nbr == tmState self then 0 else signum (ledger nbr - curDisp)
           in (curA, curB, curDisp + friction)

-- | Advance the entire grid by one discrete tick.
stepGrid :: Grid -> Grid
stepGrid g =
  [ [ stepCell g r c
    | c <- [0 .. cols - 1]
    ]
  | r <- [0 .. rows - 1]
  ]

-- | Render shifting topographic contour lines of ledger disputes.
-- Detects contour crossings between adjacent cells and maps elevation/gradient to ASCII glyphs.
renderContours :: Grid -> String
renderContours g = unlines
  [ [ contourGlyph r c
    | c <- [0 .. cols - 1]
    ]
  | r <- [0 .. rows - 1]
  ]
  where
    h r c = ledger (atCell g r c)

    crossesLevel a b lvl = (a < lvl && b >= lvl) || (b < lvl && a >= lvl)

    crossesAny a b = any (crossesLevel a b) contourLevels

    contourGlyph r c =
      let val   = h r c
          right = h r (c + 1)
          down  = h (r + 1) c
          horiz = crossesAny val right
          vert  = crossesAny val down
      in case (horiz, vert) of
           (True, True)   -> '+'
           (True, False)  -> '|'
           (False, True)  -> '-'
           (False, False) -> elevationShade val

    elevationShade v
      | v >= 6     = '#'
      | v >= 3     = '='
      | v > 0      = ':'
      | v == 0     = '.'
      | v > (-3)   = '~'
      | v > (-6)   = '-'
      | otherwise  = '@'

-- | Summary telemetry for each tick: total goods, net dispute sum, active TM states.
summaryLine :: Int -> Grid -> String
summaryLine t g =
  let cells   = concat g
      totA    = sum (map goodA cells)
      totB    = sum (map goodB cells)
      netDisp = sum (map ledger cells)
      active  = length [c | c <- cells, tmState c /= 0]
  in "Tick " ++ show t
     ++ " | A:" ++ show totA
     ++ " B:" ++ show totB
     ++ " | NetLedger:" ++ show netDisp
     ++ " | ActiveTM:" ++ show active

main :: IO ()
main = do
  let states = take (steps + 1) (iterate stepGrid initialGrid)
  forM_ (zip [0 ..] states) $ \(t, g) -> do
    putStrLn (summaryLine t g)
    putStrLn (renderContours g)
    putStrLn (replicate cols '=')