{-# LANGUAGE OverloadedStrings #-}

module Sygnal.Fcm (makeGcmPushkin) where

import Config (GcmConfig (..))
import Data.Aeson.Key (Key)
import Data.Maybe (catMaybes)
import Data.Text (Text, pack, unpack)
import Notify.FCM
import Notify.FCMAuth (AccessToken (..), getAccessToken, loadServiceAccount)
import Sygnal.Pushkin
import Types

makeGcmPushkin :: AppId -> GcmConfig -> IO Pushkin
makeGcmPushkin name cfg = do
  sa <- loadServiceAccount (unpack (serviceAccountFile cfg))
  pure
    Pushkin
      { pushkinName = name
      , dispatch = \n device _ctx -> do
          tok <- getAccessToken sa
          let msg =
                FcmMessage
                  { fmToken = pushkey device
                  , fmNotification = Nothing
                  , fmAndroid = Just (AndroidConfig (fcmPriority (prio n)) (Just "3600s"))
                  , fmData = Just (buildFcmData n)
                  }
          result <- sendPush (projectId cfg) (unAccessToken tok) msg
          print ("ServiceAccountFile from Config: " <> show sa)
          print result
          pure $ case result of
            Right _ -> Processed []
            Left _ -> Processed [] -- need to handle error
      }

fcmPriority :: Maybe Text -> Text
fcmPriority (Just "low") = "NORMAL"
fcmPriority _ = "HIGH"

buildFcmData :: Notification -> [(Key, Text)]
buildFcmData n =
  catMaybes
    [ (,) "event_id" <$> eventId n
    , (,) "room_id" <$> roomId n
    , (,) "type" <$> typeNotify n
    , (,) "sender" <$> sender n
    , (,) "sender_display_name" <$> senderDisplayName n
    , (,) "room_name" <$> roomName n
    , (,) "room_alias" <$> roomAlias n
    , (,) "membership" <$> membership n
    , Just ("prio", maybe "high" prioData (prio n))
    ]
    <> countFields (counts n)
 where
  prioData "low" = "normal"
  prioData _ = "high"
  countFields Nothing = []
  countFields (Just c) =
    catMaybes
      [ (,) "unread" . pack . show <$> unread c
      , (,) "missed_calls" . pack . show <$> missedCalls c
      ]
