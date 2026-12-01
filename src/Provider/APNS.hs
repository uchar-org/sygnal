{-# LANGUAGE OverloadedStrings #-}

module Provider.APNS (ApnsState, makeApnsState, apnsDispatch, buildApsPayload, mergeRootFields, ApsPayload) where

import Config (ApnsConfig (..))
import Control.Applicative ((<|>))
import Control.Concurrent.STM (TVar, newTVarIO)
import Control.Monad.IO.Class (liftIO)
import Crypto.PubKey.ECC.ECDSA qualified as ECDSA
import Data.Aeson
  ( Object
  , Options (..)
  , ToJSON (..)
  , camelTo2
  , defaultOptions
  , encode
  , genericToJSON
  , object
  , withObject
  , (.!=)
  , (.:)
  , (.:?)
  , (.=)
  )
import Data.Aeson qualified as Aeson
import Data.Aeson.KeyMap qualified as KM
import Data.Aeson.Types (parseMaybe)
import Data.ByteArray.Encoding (Base (..), convertFromBase, convertToBase)
import Data.ByteString (ByteString)
import Data.ByteString.Lazy qualified as BL
import Data.Char (isHexDigit)
import Data.Maybe (catMaybes, fromMaybe, isJust, isNothing)
import Data.Text (Text)
import Data.Text qualified as T
import Data.Text.Encoding qualified as TE
import GHC.Generics (Generic)
import Katip
import Notify.APNS
import Sygnal.Logger (logDebug, logError, logInfo, logWarn, noLeakLog)
import Types

data ApnsState = ApnsState
  { asConfig :: !ApnsConfig
  , asPrivKey :: !ECDSA.PrivateKey
  , asJwtCache :: !(TVar (Maybe ApnsJwt))
  , asConn :: !ApnsConn
  }

makeApnsState :: ApnsConfig -> IO ApnsState
makeApnsState cfg = do
  privKey <- loadP8Key (T.unpack cfg.apnsKeyFile)
  jwtCache <- newTVarIO Nothing
  conn <- newApnsConn (apnsHost cfg.apnsSandbox)
  pure
    ApnsState
      { asConfig = cfg
      , asPrivKey = privKey
      , asJwtCache = jwtCache
      , asConn = conn
      }

apnsDispatch :: (?logEnv :: LogEnv) => ApnsState -> Notification -> Device -> Text -> IO DispatchResult
apnsDispatch st n device reqId =
  let nmsps = Namespace [T.pack ("APNS_PROVIDER:" <> show reqId)]
   in runKatipContextT ?logEnv (mempty :: LogContexts) nmsps $ do
        let token = normalizeToken device.pushkey
            priority = notifPriority n.prio
            devDp = device.devData >>= (.defaultPayload)
            isEventIdOnly =
              isJust n.eventId
                && ( isNothing n.typeNotify
                       || (device.devData >>= (.format)) == Just "event_id_only"
                   )
            -- Build (payload, pushType, collapseKey) or Nothing to skip sending.
            mDispatch
              | st.asConfig.apnsVoip =
                  let pl = encode (mergeRootFields devDp (buildVoipPayload n))
                   in Just (pl, ApnsPushVoip, n.eventId)
              | otherwise =
                  case buildApsPayload st.asConfig.apnsSendBadgeCounts isEventIdOnly n device.tweaks devDp of
                    Nothing -> Nothing
                    Just apsPayload ->
                      let pl = encode (mergeRootFields devDp (toJSON apsPayload))
                          pt =
                            if isJust apsPayload.apAps.adAlert || isJust apsPayload.apAps.adBadge then
                              ApnsPushAlert
                            else
                              ApnsPushBackground
                       in Just (pl, pt, Nothing)
        case mDispatch of
          Nothing -> pure (Processed [])
          Just (payload, pt, collapse) -> do
            let apnReq =
                  ApnsRequest
                    { sandbox = st.asConfig.apnsSandbox
                    , privKey = st.asPrivKey
                    , jwtCache = st.asJwtCache
                    , keyId = st.asConfig.apnsKeyId
                    , teamId = st.asConfig.apnsTeamId
                    , topic = st.asConfig.apnsBundleId
                    , priority = priority
                    , pushType = pt
                    , token = token
                    , payload = payload
                    , collapseKey = collapse
                    }
            logDebug $ logStr $ "APS token: " <> T.unpack (noLeakLog 8 token)
            logDebug $ logStr $ "APS sandbox: " <> show st.asConfig.apnsSandbox
            logDebug $ logStr $ "APS topic: " <> T.unpack st.asConfig.apnsBundleId
            logInfo $ logStr $ "APS payload: " <> T.unpack (TE.decodeUtf8 (BL.toStrict payload))
            result <- liftIO $ sendApns st.asConn apnReq
            case result of
              Right () -> do
                logInfo "Delivered"
                pure (Processed [])
              Left ApnsBadDeviceToken -> do
                logWarn "Bad device token — rejecting"
                pure (Processed [token])
              Left ApnsUnregistered -> do
                logWarn "Device unregistered — rejecting"
                pure (Processed [token])
              Left ApnsRateLimit -> do
                logWarn "Rate limited — temporary failure"
                pure (TemporaryFailure (Just 5))
              Left (ApnsServerError e reason) -> do
                logError $ logStr $ "APNS server error: " <> show e <> " reason=" <> show reason
                pure (TemporaryFailure Nothing)
              Left (ApnsNetworkError e) -> do
                logError $ logStr $ "APNS network error: " <> show e
                pure (TemporaryFailure Nothing)

buildVoipPayload :: Notification -> Aeson.Value
buildVoipPayload n =
  Aeson.object
    $ catMaybes
      [ ("event_id" .=) <$> n.eventId
      , ("room_id" .=) <$> n.roomId
      , ("sender" .=) <$> n.sender
      , ("sender_display_name" .=) <$> n.senderDisplayName
      , ("room_name" .=) <$> n.roomName
      , ("room_alias" .=) <$> n.roomAlias
      ]

notifPriority :: Maybe Text -> ApnsPriority
notifPriority (Just "low") = ApnsLow
notifPriority _ = ApnsHigh

normalizeToken :: Text -> Text
normalizeToken t
  | T.length t == 64 && T.all isHexDigit t = T.toLower t
  | otherwise =
      case convertFromBase Base64 (TE.encodeUtf8 t) of
        Right bytes -> TE.decodeUtf8 (convertToBase Base16 (bytes :: ByteString))
        Left _ -> t

mergeRootFields :: Maybe Object -> Aeson.Value -> Aeson.Value
mergeRootFields Nothing v = v
mergeRootFields (Just dp) (Aeson.Object obj) =
  Aeson.Object (obj <> KM.delete "aps" dp)
mergeRootFields _ v = v

defaultAlert :: Maybe Object -> Maybe ApsAlert
defaultAlert dp = dp >>= parseMaybe parseAl . Aeson.Object
 where
  parseAl = withObject "default_payload" $ \o -> do
    aps <- o .: "aps"
    alert <- aps .: "alert"
    locKey <- alert .: "loc-key"
    locArgs <- alert .:? "loc-args" .!= []
    pure ApsAlert{alLocKey = locKey, alLocArgs = locArgs}

data ApsAlert = ApsAlert
  { alLocKey :: !Text
  , alLocArgs :: ![Text]
  }

instance ToJSON ApsAlert where
  toJSON a = object ["loc-key" .= a.alLocKey, "loc-args" .= a.alLocArgs]

data ApsDict = ApsDict
  { adMutableContent :: !Int
  , adContentAvailable :: !(Maybe Int)
  , adBadge :: !(Maybe Int)
  , adAlert :: !(Maybe ApsAlert)
  }

instance ToJSON ApsDict where
  toJSON d =
    object
      $ catMaybes
        [ Just ("mutable-content" .= d.adMutableContent)
        , ("content-available" .=) <$> d.adContentAvailable
        , ("badge" .=) <$> d.adBadge
        , ("alert" .=) <$> d.adAlert
        ]

data ApsPayload = ApsPayload
  { apAps :: !ApsDict
  , apEventId :: !(Maybe Text)
  , apRoomId :: !(Maybe Text)
  , apSender :: !(Maybe Text)
  , apSenderDisplayName :: !(Maybe Text)
  , apRoomName :: !(Maybe Text)
  , apRoomAlias :: !(Maybe Text)
  , apMembership :: !(Maybe Text)
  , apType :: !(Maybe Text)
  , apUserIsTarget :: !(Maybe Bool)
  , apUnreadCount :: !(Maybe Int)
  , apMissedCalls :: !(Maybe Int)
  }
  deriving (Generic)

apsOptions :: Options
apsOptions =
  defaultOptions
    { fieldLabelModifier = camelTo2 '_' . drop 2
    , omitNothingFields = True
    }

instance ToJSON ApsPayload where
  toJSON = genericToJSON apsOptions

buildApsPayload :: Bool -> Bool -> Notification -> Maybe Tweaks -> Maybe Object -> Maybe ApsPayload
buildApsPayload sendBadgeCounts isEventIdOnly n _tw dp
  -- Full payload: no alert and no badge → sygnal-py returns None, don't send
  | not isEventIdOnly, isNothing alert, isNothing badge = Nothing
  | otherwise =
      Just
        ApsPayload
          { apAps =
              ApsDict
                { adMutableContent = 1
                , adContentAvailable = if isEventIdOnly then Just 1 else Nothing
                , adBadge =
                    if isEventIdOnly then
                      Nothing
                    else
                      badge
                , adAlert =
                    if isEventIdOnly then
                      defaultAlert dp <|> Just (ApsAlert "Notification" [])
                    else
                      alert
                }
          , apEventId = if isEventIdOnly then n.eventId else alerted n.eventId
          , apRoomId = if isEventIdOnly then n.roomId else alerted n.roomId
          , apSender = Nothing
          , apSenderDisplayName = Nothing
          , apRoomName = Nothing
          , apRoomAlias = Nothing
          , apMembership = Nothing
          , apType = Nothing
          , apUserIsTarget = Nothing
          , apUnreadCount =
              if isEventIdOnly && sendBadgeCounts then
                n.counts >>= (.unread)
              else
                Nothing
          , apMissedCalls =
              if isEventIdOnly && sendBadgeCounts then
                n.counts >>= (.missedCalls)
              else
                Nothing
          }
 where
  alert = apsAlert n
  badge = if sendBadgeCounts then apnsBadge n.counts else Nothing
  alerted x = if isJust alert then x else Nothing

maxFieldLen :: Int
maxFieldLen = 1024

clip :: Text -> Text
clip = T.take maxFieldLen

senderName :: Notification -> Text
senderName n = clip $ case (n.senderDisplayName, n.sender) of
  (Just d, _) -> d
  (Nothing, Just s) -> s
  _ -> " "

roomDisplay :: Notification -> Maybe Text
roomDisplay n = clip <$> (n.roomName <|> n.roomAlias)

contentTextField :: Aeson.Key -> Notification -> Maybe Text
contentTextField key n =
  n.content >>= parseMaybe (Aeson.withObject "content" (Aeson..: key))

apnsBadge :: Maybe Counts -> Maybe Int
apnsBadge Nothing = Nothing
apnsBadge (Just c) = case (c.unread, c.missedCalls) of
  (Nothing, Nothing) -> Nothing
  (u, m) -> Just (fromMaybe 0 u + fromMaybe 0 m)

apsAlert :: Notification -> Maybe ApsAlert
apsAlert n =
  let name = senderName n
   in case n.typeNotify of
        Nothing -> Nothing
        Just t
          | t `elem` ["m.room.message", "m.room.encrypted"] -> Just (msgAlert n name)
          | t == "m.call.invite" -> Just (callAlert n name)
          | t == "m.room.member" -> memberAlert n name
          | otherwise -> Just ApsAlert{alLocKey = "MSG_FROM_USER", alLocArgs = [name]}

msgAlert :: Notification -> Text -> ApsAlert
msgAlert n name =
  let room = roomDisplay n
      msgtype = contentTextField "msgtype" n
      body = clip <$> contentTextField "body" n
      isImage = msgtype == Just "m.image"
      (contentDisplay, actionDisplay) = case msgtype of
        Just "m.emote" -> (Nothing, body)
        _ -> (body, Nothing)
   in case (room, isImage, contentDisplay, actionDisplay) of
        (Just r, True, cd, _) -> ApsAlert "IMAGE_FROM_USER_IN_ROOM" (catMaybes [Just name, cd, Just r])
        (Just r, _, Just c, _) -> ApsAlert "MSG_FROM_USER_IN_ROOM_WITH_CONTENT" [name, r, c]
        (Just r, _, _, Just a) -> ApsAlert "ACTION_FROM_USER_IN_ROOM" [r, name, a]
        (Just r, _, _, _) -> ApsAlert "MSG_FROM_USER_IN_ROOM" [name, r]
        (Nothing, True, cd, _) -> ApsAlert "IMAGE_FROM_USER" (catMaybes [Just name, cd])
        (Nothing, _, Just c, _) -> ApsAlert "MSG_FROM_USER_WITH_CONTENT" [name, c]
        (Nothing, _, _, Just a) -> ApsAlert "ACTION_FROM_USER" [name, a]
        (Nothing, _, _, _) -> ApsAlert "MSG_FROM_USER" [name]

callAlert :: Notification -> Text -> ApsAlert
callAlert n name =
  let isVideo = fromMaybe False $ do
        val <- n.content
        offer <- parseMaybe (Aeson.withObject "content" (Aeson..: "offer")) val
        sdp <- parseMaybe (Aeson.withObject "offer" (Aeson..: "sdp")) offer
        pure (T.isInfixOf "m=video" sdp)
   in ApsAlert (if isVideo then "VIDEO_CALL_FROM_USER" else "VOICE_CALL_FROM_USER") [name]

memberAlert :: Notification -> Text -> Maybe ApsAlert
memberAlert n name =
  case (n.userIsTarget, n.membership) of
    (Just True, Just "invite") ->
      Just
        $ maybe
          (ApsAlert "USER_INVITE_TO_CHAT" [name])
          ((\r -> ApsAlert "USER_INVITE_TO_NAMED_ROOM" [name, r]) . clip)
          (n.roomName <|> n.roomAlias)
    _ -> Nothing
