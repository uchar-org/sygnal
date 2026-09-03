{-# LANGUAGE OverloadedStrings #-}

module Provider.APNS (ApnsState, makeApnsState, apnsDispatch) where

import Config (ApnsConfig (..))
import Control.Concurrent.STM (TVar, newTVarIO)
import Crypto.PubKey.ECC.ECDSA qualified as ECDSA
import Data.Aeson (Options (..), ToJSON (..), camelTo2, defaultOptions, encode, genericToJSON, object, (.=))
import Data.Maybe (catMaybes, fromMaybe, isJust)
import Data.Text (Text)
import Data.Text qualified as T
import GHC.Generics (Generic)
import Notify.APNS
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

apnsDispatch :: ApnsState -> Notification -> Device -> Text -> IO DispatchResult
apnsDispatch st n device _reqId = do
  let token = device.pushkey
      priority = notifPriority n.prio
      payload = encode (buildApsPayload n device.tweaks)
  result <-
    sendApns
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
  pure $ case result of
    Right () -> Processed []
    Left ApnsBadDeviceToken -> Processed [token]
    Left ApnsUnregistered -> Processed [token]
    Left ApnsRateLimit -> TemporaryFailure (Just 5)
    Left (ApnsServerError _) -> TemporaryFailure Nothing
    Left (ApnsNetworkError _) -> TemporaryFailure Nothing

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
  , adBadge :: !(Maybe Int)
  , adSound :: !(Maybe Text)
  , adAlert :: !(Maybe ApsAlert)
  }

instance ToJSON ApsDict where
  toJSON d =
    object
      $ catMaybes
        [ Just ("content-available" .= d.adContentAvailable)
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
          , adBadge = n.counts >>= (.unread)
          , adSound = case n.prio of
              Just "low" -> Nothing
              _ -> Just (fromMaybe "default" (tw >>= (.sound)))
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

apsLocKey :: Notification -> Maybe Text
apsLocKey n = case n.typeNotify of
  Just t
    | t `elem` ["m.room.message", "m.room.encrypted"] ->
        Just $ if isJust n.roomName then "MSG_FROM_USER_IN_ROOM" else "MSG_FROM_USER"
  _ -> case n.membership of
    Just "invite" ->
      Just $ if isJust n.roomName then "INVITE_FROM_USER_TO_ROOM" else "INVITE_FROM_USER"
    _ -> Nothing
