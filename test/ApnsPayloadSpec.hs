{-# LANGUAGE OverloadedStrings #-}

module ApnsPayloadSpec (tests) where

import Data.Aeson (Value (..), decode, toJSON)
import Data.Aeson.Encode.Pretty (Config (..), Indent (..), defConfig, encodePretty')
import Data.ByteString.Lazy qualified as BL
import Data.List (sort)
import Data.Maybe (isJust, isNothing)
import Provider.APNS (ApsPayload, buildApsPayload, mergeRootFields)
import System.Directory (listDirectory)
import System.FilePath (dropExtension, takeExtension, (</>))
import Test.Tasty (TestTree, testGroup)
import Test.Tasty.Golden (goldenVsString)
import Types

sendBadgeCounts :: Bool
sendBadgeCounts = True

requestsDir :: FilePath
requestsDir = "test/requests"

outputsDir :: FilePath
outputsDir = "test/outputs"

prettyConfig :: Config
prettyConfig = defConfig{confIndent = Spaces 2, confCompare = compare}

encodeGolden :: Value -> BL.ByteString
encodeGolden v = encodePretty' prettyConfig v <> "\n"

buildPayload :: Notification -> Value
buildPayload n = case n.devices of
  [] -> Null
  (device : _) ->
    let devDp = device.devData >>= (.defaultPayload)
        isEventIdOnly =
          isJust n.eventId
            && ( isNothing n.typeNotify
                   || (device.devData >>= (.format)) == Just "event_id_only"
               )
     in case buildApsPayload sendBadgeCounts isEventIdOnly n device.tweaks devDp of
          Nothing -> Null
          Just p -> mergeRootFields devDp (toJSON @ApsPayload p)

makeTestCase :: String -> TestTree
makeTestCase name =
  goldenVsString name (outputsDir </> name <> ".json") do
    reqBytes <- BL.readFile (requestsDir </> name <> ".json")
    case decode reqBytes of
      Nothing -> fail ("Failed to parse request JSON: " <> name)
      Just n -> return $ encodeGolden (buildPayload n)

tests :: IO TestTree
tests = do
  files <- sort . filter (\f -> takeExtension f == ".json") <$> listDirectory requestsDir
  let names = map dropExtension files
  pure $ testGroup "APNS (sygnal-hs vs sygnal-py)" (map makeTestCase names)
