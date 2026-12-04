{-# LANGUAGE BangPatterns #-}
-- X:1
-- T:Living Room Score
-- M:4/4
-- L:1/8
-- K:Cmaj
-- NOTES: C4 E4 G4 B4 D5 G4 E4 C4

import Control.Concurrent (threadDelay)
import Control.Exception (SomeException, try)
import Data.Char (isDigit)
import Data.List (isPrefixOf)
import System.Directory (doesFileExist, removeFile)
import System.Environment (getExecutablePath)
import System.Exit (ExitCode(..))
import System.IO (hFlush, stdout)
import System.Process (readProcessWithExitCode)

-- Scale used for ambient-driven note mutation
scale :: [String]
scale = ["C4", "D4", "E4", "F4", "G4", "A4", "B4", "C5", "D5", "E5", "G5"]

-- Locate this source file if running via runhaskell or named <exe>.hs
findSelfSource :: IO (Maybe FilePath)
findSelfSource = do
  exe <- getExecutablePath
  let candidates = ["score.hs", "Main.hs", exe ++ ".hs"]
  firstExisting candidates
  where
    firstExisting [] = return Nothing
    firstExisting (p:ps) = do
      ok <- doesFileExist p
      if ok then return (Just p) else firstExisting ps

-- Record ~0.5s of ambient audio and estimate peak/RMS byte energy (0.0 .. 1.0)
sampleAmbientNoise :: IO Double
sampleAmbientNoise = do
  let tmpRaw = "/tmp/ambient_score_sample.raw"
  res <- try (readProcessWithExitCode "rec" ["-q", "-t", "raw", "-r", "8000", "-e", "signed-integer", "-b", "8", "-c", "1", tmpRaw, "trim", "0", "0.4"] "")
           :: IO (Either SomeException (ExitCode, String, String))
  case res of
    Right (ExitSuccess, _, _) -> do
      rawRes <- try (readFile tmpRaw) :: IO (Either SomeException String)
      _ <- try (removeFile tmpRaw) :: IO (Either SomeException ())
      case rawRes of
        Right bytes | not (null bytes) ->
          let amps = [fromIntegral (abs (fromEnum b - 128)) / 128.0 :: Double | b <- bytes]
              avg  = sum amps / fromIntegral (length amps)
          in return (min 1.0 (avg * 4.0))
        _ -> return 0.25
    _ -> return 0.25

-- Convert note token like "G4" or "C5" to frequency in Hz
noteToFreq :: String -> Double
noteToFreq note =
  let (pitch, octStr) = span (not . isDigit) note
      oct = if null octStr then 4 else read octStr :: Int
      semitone = case pitch of
        "C"  -> -9
        "D"  -> -7
        "E"  -> -5
        "F"  -> -4
        "G"  -> -2
        "A"  -> 0
        "B"  -> 2
        _    -> 0
      midiOffset = semitone + (oct - 4) * 12
  in 440.0 * (2.0 ** (fromIntegral midiOffset / 12.0))

-- Play a single note aloud using SoX `play` synth, falling back to `say`
playNoteAloud :: String -> IO ()
playNoteAloud note = do
  let freq = show (noteToFreq note)
  res <- try (readProcessWithExitCode "play" ["-q", "-n", "synth", "0.28", "sine", freq, "fade", "t", "0.01", "0.27", "0.08"] "")
           :: IO (Either SomeException (ExitCode, String, String))
  case res of
    Right (ExitSuccess, _, _) -> return ()
    _ -> do
      _ <- try (readProcessWithExitCode "say" [note] "") :: IO (Either SomeException (ExitCode, String, String))
      return ()

-- Parse notes from the "-- NOTES:" score line
parseNotes :: [String] -> [String]
parseNotes ls =
  case [drop 9 l | l <- ls, "-- NOTES:" `isPrefixOf` l] of
    (nsLine:_) -> words nsLine
    []         -> ["C4", "E4", "G4", "C5"]

-- Mutate one note based on ambient room energy (0.0 .. 1.0)
mutateNotes :: Double -> Int -> [String] -> [String]
mutateNotes energy step ns
  | null ns   = ns
  | otherwise =
      let idx = step `mod` length ns
          scaleIdx = min (length scale - 1) (floor (energy * fromIntegral (length scale) * 0.999))
          newNote = scale !! scaleIdx
          (before, _:after) = splitAt idx ns
      in before ++ [newNote] ++ after

-- Rewrite the "-- NOTES:" score comment in this Haskell source file
updateSourceScore :: FilePath -> [String] -> IO ()
updateSourceScore path newNotes = do
  content <- readFile path
  let updatedLines =
        [ if "-- NOTES:" `isPrefixOf` l
            then "-- NOTES: " ++ unwords newNotes
            else l
        | l <- lines content
        ]
  writeFile path (unlines updatedLines)

-- Play the score while listening to room noise and mutating the source file
performLoop :: Maybe FilePath -> Int -> IO ()
performLoop mSrc step = do
  srcLines <- case mSrc of
    Just p  -> lines <$> readFile p
    Nothing -> return ["-- NOTES: C4 E4 G4 B4 D5 G4 E4 C4"]
  let notes = parseNotes srcLines
      currentNote = notes !! (step `mod` max 1 (length notes))
  putStrLn $ "[Step " ++ show step ++ "] Playing " ++ currentNote ++ " | Score: " ++ unwords notes
  hFlush stdout
  playNoteAloud currentNote
  energy <- sampleAmbientNoise
  let mutated = mutateNotes energy step notes
  case mSrc of
    Just p  -> updateSourceScore p mutated
    Nothing -> return ()
  threadDelay 120000
  performLoop mSrc (step + 1)

main :: IO ()
main = do
  mSrc <- findSelfSource
  performLoop mSrc 0