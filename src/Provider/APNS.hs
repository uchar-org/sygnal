{-# LANGUAGE OverloadedStrings #-}

module Provider.APNS (ApnsState, makeApnsState, apnsDispatch) where

import Config (ApnsConfig (..))
import Control.Concurrent.STM (TVar, newTVarIO)
import Control.Monad.IO.Class (liftIO)
import Crypto.PubKey.ECC.ECDSA qualified as ECDSA
import Data.Aeson (Options (..), ToJSON (..), camelTo2, defaultOptions, encode, genericToJSON, object, (.=))
import Data.Maybe (catMaybes, fromMaybe, isJust)
import Data.Text (Text)
import Data.Text qualified as T
import Data.Text.Lazy qualified as TL
import Data.Text.Lazy.Encoding (decodeUtf8)
import GHC.Generics (Generic)
import Katip
import Notify.APNS
import Sygnal.Logger (logDebug, logError, logInfo, logWarn)
import Types

data ApnsState = ApnsState
  { asConfig :: !ApnsConfig
  , asPrivKey :: !ECDSA.PrivateKey
  , asJwtCache :: !(TVar (Maybe ApnsJwt))
  }

makeApnsState :: ApnsConfig -> IO ApnsState
makeApnsState cfg = do
  privKey <- loadP8Key (T.unpack cfg.apnsKeyFile)
  jwtCache <- newTVarIO Nothing
  pure
    ApnsState
      { asConfig = cfg
      , asPrivKey = privKey
      , asJwtCache = jwtCache
      }

apnsDispatch :: (?logEnv :: LogEnv) => ApnsState -> Notification -> Device -> Text -> IO DispatchResult
apnsDispatch st n device _reqId =
  runKatipContextT ?logEnv (mempty :: LogContexts) "APNS_PROVIDER" $ do
    let token = device.pushkey
        priority = notifPriority n.prio
        apsPayload = buildApsPayload n device.tweaks
        payload = encode apsPayload
    logDebug $ logStr $ "APS payload: " <> TL.unpack (decodeUtf8 payload)
    result <-
      liftIO
        $ sendApns
          ApnsRequest
            { sandbox = st.asConfig.apnsSandbox
            , privKey = st.asPrivKey
            , jwtCache = st.asJwtCache
            , keyId = st.asConfig.apnsKeyId
            , teamId = st.asConfig.apnsTeamId
            , topic = st.asConfig.apnsBundleId
            , priority = priority
            , token = token
            , payload = payload
            }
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
      Left (ApnsServerError e) -> do
        logWarn $ logStr $ "APNS server error: " <> show e
        pure (TemporaryFailure Nothing)
      Left (ApnsNetworkError e) -> do
        logError $ logStr $ "APNS network error: " <> show e
        pure (TemporaryFailure Nothing)

notifPriority :: Maybe Text -> ApnsPriority
notifPriority (Just "low") = ApnsLow
notifPriority _ = ApnsHigh

-- ---------------------------------------------------------------------
-- Typed APS payload
-- ---------------------------------------------------------------------

data ApsAlert = ApsAlert {alLocKey :: !Text}

instance ToJSON ApsAlert where
  toJSON a = object ["loc-key" .= a.alLocKey]

data ApsDict = ApsDict
  { adContentAvailable :: !Int
  , adMutableContent :: !Int
  , adBadge :: !(Maybe Int)
  , adSound :: !(Maybe Text)
  , adAlert :: !(Maybe ApsAlert)
  }

instance ToJSON ApsDict where
  toJSON d =
    object
      $ catMaybes
        [ Just ("content-available" .= d.adContentAvailable)
        , Just ("mutable-content" .= d.adMutableContent)
        , ("badge" .=) <$> d.adBadge
        , ("sound" .=) <$> d.adSound
        , ("alert" .=) <$> d.adAlert
        ]

-- Nothing fields omitted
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

buildApsPayload :: Notification -> Maybe Tweaks -> ApsPayload
buildApsPayload n tw =
  ApsPayload
    { apAps =
        ApsDict
          { adContentAvailable = 1
          , adMutableContent = 1
          , adBadge = n.counts >>= (.unread)
          , adSound =
              if isHighlight
                then Just configuredSound
                else case n.prio of
                  Just "low" -> Nothing
                  _ -> Just configuredSound
          , adAlert = ApsAlert <$> apsLocKey n
          }
    , apEventId = n.eventId
    , apRoomId = n.roomId
    , apSender = n.sender
    , apSenderDisplayName = n.senderDisplayName
    , apRoomName = n.roomName
    , apRoomAlias = n.roomAlias
    , apMembership = n.membership
    , apType = n.typeNotify
    , apUserIsTarget = n.userIsTarget
    }
 where
  isHighlight = fromMaybe False (tw >>= (.highlight))
  configuredSound = fromMaybe "default" (tw >>= (.sound))

apsLocKey :: Notification -> Maybe Text
apsLocKey n = case n.typeNotify of
  Just t
    | t `elem` ["m.room.message", "m.room.encrypted"] ->
        Just $ if isJust n.roomName then "MSG_FROM_USER_IN_ROOM" else "MSG_FROM_USER"
  _ -> case n.membership of
    Just "invite" ->
      Just $ if isJust n.roomName then "INVITE_FROM_USER_TO_ROOM" else "INVITE_FROM_USER"
    _ -> Nothing
