#!/usr/bin/env cabal
{- cabal:
build-depends:
    base >= 4.16 && < 5
  , gloss >= 1.13 && < 1.15
  , network >= 3.1 && < 3.3
  , stm >= 2.5 && < 2.6
  , containers >= 0.6 && < 0.8
  , random >= 1.2 && < 1.3
  , time >= 1.11 && < 1.15
-}

-- Live Network-Traffic Cartographer (Gloss + UDP/TCP-like Datagram Listener + Synthetic Fallback)
-- Renders incoming packets as migrating birds whose flight paths bend around congested
-- nodes/links and coalesce into murmuration flocks during high-frequency service chatter.
--
-- Run with: `cabal run` on this file (or `runhaskell` if packages are in global/user env).

{-# LANGUAGE BangPatterns #-}
{-# LANGUAGE RecordWildCards #-}

module Main where

import Control.Concurrent (forkIO, threadDelay)
import Control.Concurrent.STM
import Control.Monad (forever, when)
import Data.List (foldl', minimumBy)
import Data.Map.Strict (Map)
import qualified Data.Map.Strict as Map
import Data.Ord (comparing)
import Graphics.Gloss
import Graphics.Gloss.Data.ViewPort (ViewPort)
import Network.Socket
import qualified Network.Socket.ByteString as NSB
import System.Environment (lookupEnv)
import System.Random (RandomGen, mkStdGen, randomR)
import System.Time.Clock.POSIX (getPOSIXTime) -- fallback via Data.Time.Clock.POSIX below

import qualified Data.Time.Clock.POSIX as POSIX

-- | 2D vector alias for clarity in steering & congestion fields
type Vec2 = (Float, Float)

-- | Identifies a microservice endpoint pair (source -> destination)
data ServiceEdge = ServiceEdge
  { srcService :: !String
  , dstService :: !String
  } deriving (Eq, Ord, Show)

-- | A congested hotspot on the topology map that deflects migrating birds
data CongestionZone = CongestionZone
  { czPos      :: !Vec2
  , czRadius   :: !Float
  , czSeverity :: !Float  -- 0.0 .. 1.0+
  } deriving (Show)

-- | A single packet rendered as a migrating bird
data Bird = Bird
  { birdId       :: !Int
  , birdEdge     :: !ServiceEdge
  , birdPos      :: !Vec2
  , birdVel      :: !Vec2
  , birdTarget   :: !Vec2
  , birdTrail    :: ![Vec2]
  , birdWingPhase:: !Float
  , birdAge      :: !Float
  , birdPayload  :: !Int     -- bytes / weight
  , birdFlocking :: !Bool    -- true when inside an active chatter murmuration
  } deriving (Show)

-- | Tracks recent chatter frequency per microservice pair to trigger murmurations
data ChatterState = ChatterState
  { recentTimestamps :: ![Double]
  , flockCenter      :: !Vec2
  } deriving (Show)

-- | Shared world state updated by network/synthetic ingest and rendered by Gloss
data World = World
  { wBirds          :: ![Bird]
  , wNextId         :: !Int
  , wZones          :: ![CongestionZone]
  , wServiceNodes   :: !(Map String Vec2)
  , wChatter        :: !(Map ServiceEdge ChatterState)
  , wRng            :: !StdGen
  , wPacketCount    :: !Int
  , wMurmurationCnt :: !Int
  , wSimTime        :: !Float
  }

-- | Incoming packet event from socket or synthetic generator
data PacketEvent = PacketEvent
  { peSrc     :: !String
  , peDst     :: !String
  , peBytes   :: !Int
  , peHotspot :: !(Maybe Vec2)
  }

-- Window width/height
winW, winH :: Int
winW = 1280
winH = 800

-- Chatter murmuration threshold: packets within window (seconds) required to murmur
chatterWindowSec :: Double
chatterWindowSec = 1.6

chatterMinPackets :: Int
chatterMinPackets = 7

-- Vector helpers
vAdd :: Vec2 -> Vec2 -> Vec2
vAdd (ax, ay) (bx, by) = (ax + bx, ay + by)
{-# INLINE vAdd #-}

vSub :: Vec2 -> Vec2 -> Vec2
vSub (ax, ay) (bx, by) = (ax - bx, ay - by)
{-# INLINE vSub #-}

vScale :: Float -> Vec2 -> Vec2
vScale s (x, y) = (s * x, s * y)
{-# INLINE vScale #-}

vLen :: Vec2 -> Float
vLen (x, y) = sqrt (x * x + y * y)
{-# INLINE vLen #-}

vNorm :: Vec2 -> Vec2
vNorm v@(x, y) =
  let l = vLen v
  in if l < 1e-5 then (0, 0) else (x / l, y / l)
{-# INLINE vNorm #-}

vLimit :: Float -> Vec2 -> Vec2
vLimit maxSpd v =
  let l = vLen v
  in if l > maxSpd && l > 1e-5
       then vScale (maxSpd / l) v
       else v
{-# INLINE vLimit #-}

vPerp :: Vec2 -> Vec2
vPerp (x, y) = (-y, x)
{-# INLINE vPerp #-}

-- Default microservice cartography layout on canvas
defaultNodes :: Map String Vec2
defaultNodes = Map.fromList
  [ ("api-gateway",  (-480,  210))
  , ("auth-service", (-240,  310))
  , ("order-core",   (-120,   40))
  , ("inventory-db", ( 160,  190))
  , ("billing-svc",  ( 140, -160))
  , ("search-idx",   ( 440,  110))
  , ("notify-bus",   ( 430, -210))
  , ("edge-ingress", (-520, -180))
  ]

initialZones :: [CongestionZone]
initialZones =
  [ CongestionZone (-20,  135) 115 0.85
  , CongestionZone (280,   20) 105 0.70
  , CongestionZone ( 20, -120)  95 0.55
  ]

initialWorld :: StdGen -> World
initialWorld rng = World
  { wBirds          = []
  , wNextId         = 1
  , wZones          = initialZones
  , wServiceNodes   = defaultNodes
  , wChatter        = Map.empty
  , wRng            = rng
  , wPacketCount    = 0
  , wMurmurationCnt = 0
  , wSimTime        = 0
  }

-- | Spawn a migrating bird from source service node toward destination service node
spawnBird :: PacketEvent -> Double -> World -> World
spawnBird PacketEvent{..} nowSec w@World{..} =
  let (srcPos, w1) = ensureNode peSrc w
      (dstPos, w2) = ensureNode peDst w1
      (jitterX, g1) = randomR (-28 :: Float, 28) (wRng w2)
      (jitterY, g2) = randomR (-28 :: Float, 28) g1
      (spdJitter, g3) = randomR (155 :: Float, 245) g2
      startPos = (fst srcPos + jitterX * 0.4, snd srcPos + jitterY * 0.4)
      targetPos = (fst dstPos + jitterX, snd dstPos + jitterY)
      dir = vNorm (vSub targetPos startPos)
      vel = vScale spdJitter dir
      edge = ServiceEdge peSrc peDst
      -- Update chatter history for this microservice pair
      prevSt = Map.findWithDefault (ChatterState [] startPos) edge (wChatter w2)
      pruned = filter (\t -> nowSec - t <= chatterWindowSec) (recentTimestamps prevSt)
      updatedTs = nowSec : pruned
      isMurmur = length updatedTs >= chatterMinPackets
      -- Compute flock center near midpoint / destination
      mid = vScale 0.5 (vAdd startPos targetPos)
      newChatter = Map.insert edge (ChatterState updatedTs mid) (wChatter w2)
      -- Boost congestion near destination or optional hotspot when packet load is heavy
      zones' = updateCongestion (wZones w2) targetPos peHotspot peBytes
      bid = wNextId w2
      bird = Bird
        { birdId        = bid
        , birdEdge      = edge
        , birdPos       = startPos
        , birdVel       = vel
        , birdTarget    = targetPos
        , birdTrail     = [startPos]
        , birdWingPhase = fromIntegral bid * 0.7
        , birdAge       = 0
        , birdPayload   = peBytes
        , birdFlocking  = isMurmur
        }
  in w2
       { wBirds          = take 420 (bird : wBirds w2)
       , wNextId         = bid + 1
       , wZones          = zones'
       , wChatter        = newChatter
       , wRng            = g3
       , wPacketCount    = wPacketCount w2 + 1
       , wMurmurationCnt = if isMurmur then wMurmurationCnt w2 + 1 else wMurmurationCnt w2
       }

ensureNode :: String -> World -> (Vec2, World)
ensureNode name w =
  case Map.lookup name (wServiceNodes w) of
    Just p  -> (p, w)
    Nothing ->
      let (x, g1) = randomR (-460 :: Float, 460) (wRng w)
          (y, g2) = randomR (-260 :: Float, 260) g1
          p = (x, y)
      in (p, w { wServiceNodes = Map.insert name p (wServiceNodes w), wRng = g2 })

updateCongestion :: [CongestionZone] -> Vec2 -> Maybe Vec2 -> Int -> [CongestionZone]
updateCongestion zs targetPos mHot bytes =
  let bump = min 0.22 (fromIntegral bytes / 6000.0)
      focus = maybe targetPos id mHot
      closestIdx =
        fst . minimumBy (comparing snd) . zip [0..] $
          map (\z -> vLen (vSub focus (czPos z))) zs
  in [ if i == closestIdx
         then z { czSeverity = min 1.6 (czSeverity z + bump) }
         else z
     | (i, z) <- zip [0..] zs
     ]

-- | Compute deflection force bending bird flight around heavy congestion zones
congestionSteering :: Vec2 -> [CongestionZone] -> Vec2
congestionSteering pos = foldl' acc (0, 0)
  where
    acc force CongestionZone{..} =
      let delta = vSub pos czPos
          dist  = vLen delta
          influenceR = czRadius * 1.65
      in if dist < influenceR && dist > 1e-4
           then
             let pushOut = vScale (1.0 - dist / influenceR) (vNorm delta)
                 -- Tangential swirl so birds arc gracefully around bottlenecks instead of stalling
                 swirl   = vScale 0.65 (vNorm (vPerp delta))
                 mag     = czSeverity * 420.0 * ((1.0 - dist / influenceR) ** 1.4)
                 steer   = vScale mag (vNorm (vAdd pushOut swirl))
             in vAdd force steer
           else force

-- | Compute murmuration (boids-style cohesion, alignment, separation) for birds on the same edge
murmurationSteering :: Bird -> [Bird] -> Float -> Vec2
murmurationSteering b peers simT =
  let sameEdge = [ p | p <- peers, birdId p /= birdId b, birdEdge p == birdEdge b ]
      neighbors = [ p | p <- sameEdge, vLen (vSub (birdPos p) (birdPos b)) < 130 ]
  in if null neighbors
       then (0, 0)
       else
         let n = fromIntegral (length neighbors)
             -- Cohesion toward local flock center
             avgPos = vScale (1.0 / n) (foldl' (\a p -> vAdd a (birdPos p)) (0, 0) neighbors)
             cohesion = vScale 1.35 (vNorm (vSub avgPos (birdPos b)))
             -- Alignment with neighbor velocity
             avgVel = vScale (1.0 / n) (foldl' (\a p -> vAdd a (birdVel p)) (0, 0) neighbors)
             alignment = vScale 1.15 (vNorm avgVel)
             -- Separation to prevent exact overlap
             sepVec = foldl' (\a p ->
               let diff = vSub (birdPos b) (birdPos p)
                   d = vLen diff
               in if d < 26 && d > 1e-4
                    then vAdd a (vScale ((26 - d) / 26) (vNorm diff))
                    else a) (0, 0) neighbors
             separation = vScale 1.8 (vNorm sepVec)
             -- Subtle undulation wave characteristic of starling murmurations
             wave = (0, sin (simT * 5.0 + fromIntegral (birdId b) * 0.4) * 35.0)
         in foldl' vAdd (0, 0) [cohesion, alignment, separation, wave]

-- | Advance simulation step
stepWorld :: Float -> Double -> World -> World
stepWorld dt nowSec w@World{..} =
  let dt' = min dt 0.05
      -- Decay congestion slowly over time as queues drain
      zones' =
        [ z { czSeverity = max 0.15 (czSeverity z - dt' * 0.09) }
        | z <- wZones
        ]
      -- Prune stale chatter windows
      chatter' = Map.mapMaybe (\st ->
        let kept = filter (\t -> nowSec - t <= chatterWindowSec) (recentTimestamps st)
        in if null kept then Nothing else Just st { recentTimestamps = kept }) wChatter
      activeEdges = Map.keys chatter'
      -- Update each bird's steering, velocity, position, and ribbon trail
      stepBird b =
        let toGoal = vSub (birdTarget b) (birdPos b)
            distGoal = vLen toGoal
            seekForce =
              if distGoal > 18
                then vScale 210.0 (vNorm toGoal)
                else vScale (-40.0) (vNorm (birdVel b))
            congForce = congestionSteering (birdPos b) zones'
            isChatter = birdEdge b `elem` activeEdges
            murmForce =
              if isChatter
                then murmurationSteering b wBirds (wSimTime + dt')
                else (0, 0)
            accel = foldl' vAdd (0, 0) [seekForce, congForce, murmForce]
            maxSpd = if isChatter then 255 else 220
            vel' = vLimit maxSpd (vAdd (birdVel b) (vScale dt' accel))
            pos' = vAdd (birdPos b) (vScale dt' vel')
            trail' = take 18 (pos' : birdTrail b)
            wingSpeed = if isChatter then 18.0 else 12.0
        in b
             { birdPos       = pos'
             , birdVel       = vel'
             , birdTrail     = trail'
             , birdWingPhase = birdWingPhase b + dt' * wingSpeed
             , birdAge       = birdAge b + dt'
             , birdFlocking  = isChatter
             }
      birds' =
        [ stepBird b
        | b <- wBirds
        , birdAge b < 9.0
        , vLen (vSub (birdTarget b) (birdPos b)) > 14
        ]
  in w
       { wBirds    = birds'
       , wZones    = zones'
       , wChatter  = chatter'
       , wSimTime  = wSimTime + dt'
       }

-- | Render the cartography canvas
renderWorld :: World -> Picture
renderWorld World{..} =
  Pictures
    [ bgGrid
    , congestionLayer
    , chatterFlockHalos
    , serviceEdgesLayer
    , birdsLayer
    , serviceNodesLayer
    , hudLayer
    ]
  where
    bgGrid = Pictures $
      [ color (makeColor 0.08 0.11 0.16 1) (Line [(-640, y), (640, y)])
      | y <- [-400, -320 .. 400]
      ] ++
      [ color (makeColor 0.08 0.11 0.16 1) (Line [(x, -400), (x, 400)])
      | x <- [-640, -560 .. 640]
      ]

    congestionLayer = Pictures
      [ let (x, y) = czPos
            sev = min 1.2 czSeverity
            outerCol = makeColor 0.95 (0.35 * (1.2 - sev)) 0.18 (0.14 * sev)
            coreCol  = makeColor 1.0  0.22 0.12 (0.28 * sev)
        in Pictures
             [ translate x y $ color outerCol (ThickCircle (czRadius * 0.5) czRadius)
             , translate x y $ color coreCol  (circleSolid (czRadius * 0.28 * sev))
             , translate (x - 36) (y + czRadius + 8) $
                 scale 0.10 0.10 $
                   color (makeColor 1.0 0.55 0.35 0.85) $
                     text ("CONGESTION " ++ show (round (sev * 100) :: Int) ++ "%")
             ]
      | CongestionZone{..} <- wZones
      ]

    chatterFlockHalos = Pictures
      [ let (fx, fy) = flockCenter st
            pulse = 45 + 12 * sin (wSimTime * 6.0)
        in translate fx fy $
             color (makeColor 0.25 0.92 0.78 0.16) (circleSolid pulse)
      | (_, st) <- Map.toList wChatter
      , length (recentTimestamps st) >= chatterMinPackets
      ]

    serviceEdgesLayer = Pictures
      [ case (Map.lookup (srcService e) wServiceNodes, Map.lookup (dstService e) wServiceNodes) of
          (Just (x1, y1), Just (x2, y2)) ->
            let isHot = Map.member e wChatter
                col = if isHot
                        then makeColor 0.25 0.95 0.80 0.32
                        else makeColor 0.30 0.45 0.65 0.14
            in color col (Line [(x1, y1), (x2, y2)])
          _ -> Blank
      | e <- Map.keys wChatter
      ]

    birdsLayer = Pictures (map drawBird wBirds)

    drawBird Bird{..} =
      let (bx, by) = birdPos
          (vx, vy) = birdVel
          angleDeg = atan2 vy vx * 180 / pi
          wingLift = sin birdWingPhase * 7.0
          -- Flocking murmuration birds glow cyan-mint; solo migrants glow warm amber/gold
          bodyCol = if birdFlocking
                      then makeColor 0.35 0.98 0.85 0.96
                      else makeColor 1.00 0.78 0.28 0.92
          trailCol = if birdFlocking
                       then makeColor 0.22 0.85 0.75 0.28
                       else makeColor 0.95 0.65 0.20 0.22
          trailPic = if length birdTrail >= 2
                       then color trailCol (Line birdTrail)
                       else Blank
          birdGlyph =
            translate bx by $
              rotate (-angleDeg) $
                color bodyCol $
                  Polygon
                    [ (10, 0)
                    , (-6, 4 + wingLift * 0.4)
                    , (-3, wingLift)
                    , (-7, 0)
                    , (-3, -wingLift)
                    , (-6, -4 - wingLift * 0.4)
                    ]
      in Pictures [trailPic, birdGlyph]

    serviceNodesLayer = Pictures
      [ translate x y $
          Pictures
            [ color (makeColor 0.14 0.22 0.34 0.95) (circleSolid 11)
            , color (makeColor 0.55 0.80 1.00 0.90) (ThickCircle 9 3)
            , translate (-26) 15 $
                scale 0.105 0.105 $
                  color (makeColor 0.85 0.92 1.00 0.92) (text svc)
            ]
      | (svc, (x, y)) <- Map.toList wServiceNodes
      ]

    hudLayer =
      translate (-615) 360 $
        scale 0.13 0.13 $
          color (makeColor 0.90 0.95 1.00 0.95) $
            text
              ( "PKTS: " ++ show wPacketCount
             ++ "   ACTIVE BIRDS: " ++ show (length wBirds)
             ++ "   MURMURATIONS: " ++ show wMurmurationCnt
              )

-- | Background thread listening on UDP port (default 9999) for JSON/line packets
--   Line format supported: "srcService,dstService,bytes" (e.g. "order-core,inventory-db,1200")
socketListener :: Int -> TQueue PacketEvent -> IO ()
socketListener port queue = do
  let hints = defaultHints { addrFlags = [AI_PASSIVE], addrSocketType = Datagram }
  addrs <- getAddrInfo (Just hints) Nothing (Just (show port))
  case addrs of
    [] -> pure ()
    (addr:_) -> do
      sock <- socket (addrFamily addr) (addrSocketType addr) (addrProtocol addr)
      bind sock (addrAddress addr)
      forever $ do
        (bs, _) <- NSB.recvFrom sock 2048
        let raw = map (toEnum . fromIntegral) (takeWhile (/= 0) (unpackBytes bs))
            parts = splitComma raw
        case parts of
          (s:d:rest) -> do
            let bSz = case rest of
                        (nStr:_) -> maybe 512 id (readsMaybe nStr)
                        []       -> 512
            atomically $ writeTQueue queue (PacketEvent s d bSz Nothing)
          _ -> pure ()
  where
    unpackBytes = id . map fromIntegral . (`zip` repeat ()) . map (fromIntegral . fromEnum) . show
    -- Safe byte conversion without extra imports
    splitComma [] = []
    splitComma str =
      let (h, t) = break (== ',') str
      in trim h : case t of
                    []     -> []
                    (_:ts) -> splitComma ts
    trim = f . f where f = reverse . dropWhile (`elem` " \r\n\t")
    readsMaybe s = case reads s of
      [(v, "")] -> Just v
      _         -> Nothing

-- | Background synthetic traffic generator producing bursts of microservice chatter
--   and periodic congestion spikes so the visualization is immediately alive.
syntheticTrafficLoop :: TQueue PacketEvent -> IO ()
syntheticTrafficLoop queue = do
  let routes =
        [ ("api-gateway",  "auth-service",  420)
        , ("api-gateway",  "order-core",    980)
        , ("order-core",   "inventory-db", 1450)
        , ("order-core",   "billing-svc",  1120)
        , ("inventory-db", "search-idx",    640)
        , ("billing-svc",  "notify-bus",    510)
        , ("edge-ingress", "api-gateway",  1600)
        ]
      go :: Int -> StdGen -> IO ()
      go step gen = do
        let (idx, g1) = randomR (0, length routes - 1) gen
            (s, d, baseBytes) = routes !! idx
            (varB, g2) = randomR (-200 :: Int, 900) g1
            pkt = PacketEvent s d (max 64 (baseBytes + varB)) Nothing
        atomically $ writeTQueue queue pkt
        -- Every 28 ticks, emit a rapid chatter burst between two services to trigger murmurations
        when (step `mod` 28 == 0) $ do
          let (cIdx, _) = randomR (0, length routes - 1) g2
              (cs, cd, _) = routes !! cIdx
          mapM_ (\_ -> atomically $ writeTQueue queue (PacketEvent cs cd 320 Nothing)) [1..9 :: Int]
        threadDelay 75000
        go (step + 1) g2
  go 1 (mkStdGen 42)

nowEpochSec :: IO Double
nowEpochSec = realToFrac <$> POSIX.getPOSIXTime

main :: IO ()
main = do
  portEnv <- lookupEnv "TRAFFIC_UDP_PORT"
  let udpPort = case portEnv >>= (\p -> case reads p of [(v,"")] -> Just v; _ -> Nothing) of
        Just p  -> p
        Nothing -> 9999
  queue <- newTQueueIO
  _ <- forkIO (socketListener udpPort queue)
  _ <- forkIO (syntheticTrafficLoop queue)
  now0 <- nowEpochSec
  let world0 = initialWorld (mkStdGen 20261208)
      displayMode = InWindow "Live Network-Traffic Cartographer" (winW, winH) (80, 60)
      bgColor = makeColor 0.04 0.06 0.10 1.0
  play
    displayMode
    bgColor
    60
    (world0, now0)
    (renderWorld . fst)
    (\_ s -> s)
    (\dt (w, _) -> do
        nowSec <- nowEpochSec
        let drain :: World -> IO World
            drain acc = do
              mPkt <- atomically $ tryReadTQueue queue
              case mPkt of
                Nothing  -> pure acc
                Just pkt -> drain (spawnBird pkt nowSec acc)
        wSpawned <- drain w
        pure (stepWorld dt nowSec wSpawned, nowSec))