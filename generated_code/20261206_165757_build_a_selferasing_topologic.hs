-- Self-erasing topological map in Haskell:
-- Queries carve permanent erosion gullies along steepest descent paths while
-- transient altitude ridges decay back toward sea level like melting wax.
-- Run with: runhaskell TopoWax.hs

import Control.Monad (forM_, when)
import Data.Array (Array, array, bounds, (!))
import Data.Char (isAlphaNum, ord)
import Data.List (foldl', intercalate, minimumBy)
import Data.Ord (comparing)
import System.IO (hFlush, stdout)

type Coord = (Int, Int)
type Grid  = Array Coord Double

data MapState = MapState
  { msWax     :: !Grid   -- Melts back toward 0.0 (sea level) over time
  , msErosion :: !Grid   -- Permanent carved gullies (non-positive depth)
  , msQueryNo :: !Int
  }

gridW, gridH :: Int
gridW = 44
gridH = 17

waxDecayRate :: Double
waxDecayRate = 0.22

gullyDepth :: Double
gullyDepth = 1.65

-- Deterministic hash in [0, 1) from coordinates and salt
hash2D :: Int -> Int -> Int -> Double
hash2D salt x y =
  let n1 = x * 374761393 + y * 668265263 + salt * 1442695041
      n2 = (n1 `div` 13) `xorish` (n1 * 1274126177)
      m  = abs (n2 * 1664525 + 1013904223) `mod` 1000000
  in fromIntegral m / 1000000.0
  where
    xorish a b = (a + b) `mod` 2147483647

smoothNoise :: Int -> Double -> Double -> Double
smoothNoise salt fx fy =
  let ix = floor fx
      iy = floor fy
      tx = fx - fromIntegral ix
      ty = fy - fromIntegral iy
      ux = tx * tx * (3.0 - 2.0 * tx)
      uy = ty * ty * (3.0 - 2.0 * ty)
      a  = hash2D salt ix iy
      b  = hash2D salt (ix + 1) iy
      c  = hash2D salt ix (iy + 1)
      d  = hash2D salt (ix + 1) (iy + 1)
      ab = a + (b - a) * ux
      cd = c + (d - c) * ux
  in ab + (cd - ab) * uy

-- Multi-octave terrain field with soft coastal taper so edges slope gently
baseTerrain :: Coord -> Double
baseTerrain (x, y) =
  let nx = fromIntegral x / fromIntegral (gridW - 1)
      ny = fromIntegral y / fromIntegral (gridH - 1)
      n1 = smoothNoise 11 (nx * 4.5) (ny * 3.0)
      n2 = smoothNoise 29 (nx * 9.0) (ny * 6.0) * 0.5
      n3 = smoothNoise 73 (nx * 18.0) (ny * 12.0) * 0.25
      ridge = (n1 + n2 + n3) / 1.75
      -- Bell mask keeps peaks inland and lets sea level frame the map
      edgeX = sin (pi * nx) ** 0.65
      edgeY = sin (pi * ny) ** 0.65
  in (ridge * 7.5 - 1.2) * edgeX * edgeY

buildGrid :: (Coord -> Double) -> Grid
buildGrid f = array bnds [ ((x, y), f (x, y)) | y <- [0 .. gridH - 1], x <- [0 .. gridW - 1] ]
  where bnds = ((0, 0), (gridW - 1, gridH - 1))

initialState :: MapState
initialState = MapState
  { msWax     = buildGrid baseTerrain
  , msErosion = buildGrid (const 0.0)
  , msQueryNo = 0
  }

altitudeAt :: MapState -> Coord -> Double
altitudeAt st c = baseTerrain stCoordFix + (msWax st ! c) * 0.45 + (msErosion st ! c)
  where stCoordFix = c

-- Melt transient wax toward sea level (0.0) and subtly round sharp crests
meltWax :: Grid -> Grid
meltWax g = buildGrid stepCell
  where
    stepCell c@(x, y) =
      let h   = g ! c
          nbrs = [ (x + dx, y + dy)
                 | dx <- [-1 .. 1], dy <- [-1 .. 1]
                 , (dx, dy) /= (0, 0)
                 , x + dx >= 0 && x + dx < gridW
                 , y + dy >= 0 && y + dy < gridH
                 ]
          avgN = sum (map (g !) nbrs) / fromIntegral (length nbrs)
          -- Blend slightly toward neighbor wax (surface tension) and decay toward 0
          tensioned = h * 0.88 + avgN * 0.12
      in tensioned * (1.0 - waxDecayRate)

-- Map a query string onto a starting coordinate inside the map
queryStart :: String -> Coord
queryStart q =
  let cleaned = filter isAlphaNum q
      codes   = if null cleaned then [42, 99] else map ord cleaned
      s1      = foldl' (\acc c -> (acc * 131 + c) `mod` 1000003) 7 codes
      s2      = foldl' (\acc c -> (acc * 137 + c * 3 + 17) `mod` 1000003) 13 codes
      marginX = max 2 (gridW `div` 8)
      marginY = max 2 (gridH `div` 6)
      sx      = marginX + (s1 `mod` max 1 (gridW - 2 * marginX))
      sy      = marginY + (s2 `mod` max 1 (gridH - 2 * marginY))
  in (sx, sy)

-- Trace a gully downhill along steepest descent, with gentle tie-breaking
traceGully :: Grid -> Coord -> [Coord]
traceGully elev start = go start [] 0
  where
    maxSteps = gridW + gridH
    go (x, y) acc steps
      | steps >= maxSteps = reverse ((x, y) : acc)
      | otherwise =
          let cands = [ ((x + dx, y + dy), elev ! (x + dx, y + dy))
                      | dx <- [-1 .. 1], dy <- [-1 .. 1]
                      , (dx, dy) /= (0, 0)
                      , x + dx >= 0 && x + dx < gridW
                      , y + dy >= 0 && y + dy < gridH
                      , not ((x + dx, y + dy) `elem` take 2 acc)
                      ]
          in case cands of
               [] -> reverse ((x, y) : acc)
               _  ->
                 let (bestCoord, bestH) = minimumBy (comparing snd) cands
                     curH = elev ! (x, y)
                 in if bestH < curH - 0.02
                      then go bestCoord ((x, y) : acc) (steps + 1)
                      else reverse ((x, y) : acc)

-- Carve a permanent gully along the traced path and lift flanking wax slightly
carveErosion :: MapState -> String -> (MapState, [Coord])
carveErosion st q =
  let meltedWax = meltWax (msWax st)
      tempElev  = buildGrid (\c -> baseTerrain c + meltedWax ! c * 0.45 + msErosion st ! c)
      path      = traceGully tempElev (queryStart q)
      pathLen   = max 1 (length path)
      -- Deeper near headwaters, tapering smoothly toward mouth
      carveMap  = [ (c, -gullyDepth * (1.0 - 0.55 * (fromIntegral i / fromIntegral pathLen)))
                  | (i, c) <- zip [0 ..] path
                  ]
      -- Displaced wax forms soft transient levees along path cells that later melt away
      leveeMap  = [ (c, 0.85) | c <- path ]
      newErosion = buildGrid $ \c ->
        let prev = msErosion st ! c
            addE = sum [ d | (pc, d) <- carveMap, pc == c ]
        in max (-6.0) (prev + addE)
      newWax = buildGrid $ \c ->
        let prevW = meltedWax ! c
            addW  = sum [ w | (pc, w) <- leveeMap, pc == c ]
        in min 8.0 (prevW + addW)
      nextState = MapState
        { msWax     = newWax
        , msErosion = newErosion
        , msQueryNo = msQueryNo st + 1
        }
  in (nextState, path)

-- ASCII contour & gully renderer:
-- '#' and '+' = high wax/altitude contours
-- '~' and '.' = sea level / gentle plains
-- 'v' / '/' / '\\' / '|' / '-' = permanent carved gullies
renderMap :: MapState -> [Coord] -> String
renderMap st lastPath =
  let header = "Query #" ++ show (msQueryNo st)
            ++ "  |  Legend: #/+ high wax ridges, . sea, v/\\/|- permanent gullies"
      rows = [ [ cellChar (x, y) | x <- [0 .. gridW - 1] ] | y <- [0 .. gridH - 1] ]
  in unlines (header : replicate (length header) '-' : rows)
  where
    cellChar c =
      let ero  = msErosion st ! c
          wax  = msWax st ! c
          alt  = baseTerrain c + wax * 0.45 + ero
          isOnPath = c `elem` lastPath
      in if ero <= -0.35
           then if isOnPath then 'v' else gullyGlyph c
         else if alt >= 3.2 then '#'
         else if alt >= 1.8 then '+'
         else if alt >= 0.4 then '='
         else if alt >= -0.35 then '.'
         else '~'

    gullyGlyph (x, y) =
      let eHere  = msErosion st ! (x, y)
          eLeft  = if x > 0 then msErosion st ! (x - 1, y) else 0
          eRight = if x + 1 < gridW then msErosion st ! (x + 1, y) else 0
          eUp    = if y > 0 then msErosion st ! (x, y - 1) else 0
          eDown  = if y + 1 < gridH then msErosion st ! (x, y + 1) else 0
      in if eDown < eHere && eDown <= eLeft && eDown <= eRight then 'v'
         else if eLeft < eRight - 0.15 then '/'
         else if eRight < eLeft - 0.15 then '\\'
         else if eUp < eDown then '|'
         else '-'

repl :: MapState -> [Coord] -> IO ()
repl st lastPath = do
  putStrLn ""
  putStrLn (renderMap st lastPath)
  putStr "Enter query (or :quit): "
  hFlush stdout
  line <- getLine
  when (line /= ":quit" && line /= ":q") $ do
    let (st', path') = carveErosion st line
    putStrLn $ "Carved gully of " ++ show (length path')
            ++ " cells; melting wax toward sea level..."
    repl st' path'

main :: IO ()
main = do
  let sampleQueries =
        [ "alpine ridge north"
        , "river basin south"
        , "canyon west"
        , "glacial valley east"
        ]
      (seededState, seededPath) =
        foldl' (\(s, _) q -> carveErosion s q) (initialState, []) sampleQueries
  putStrLn "Self-Erasing Topological Map (Haskell)"
  putStrLn $ "Seeded with " ++ show (length sampleQueries)
          ++ " initial queries (" ++ intercalate ", " sampleQueries ++ ")."
  repl seededState seededPath