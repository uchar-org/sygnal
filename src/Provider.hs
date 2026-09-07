module Provider (Provider (..), makeProvider, dispatch) where

import Config (ProviderConfig (..))
import Data.Text (Text)
import Katip (LogEnv)
import Provider.APNS (ApnsState, apnsDispatch, makeApnsState)
import Provider.FCM (FcmState, fcmDispatch, makeFcmState)
import Provider.WebPush (WebPushState, makeWebPushState, webPushDispatch)
import Types

data Provider
  = FcmProvider FcmState
  | ApnsProvider ApnsState
  | WebPushProvider WebPushState

makeProvider :: ProviderConfig -> IO Provider
makeProvider (Gcm cfg) = FcmProvider <$> makeFcmState cfg
makeProvider (Apns cfg) = ApnsProvider <$> makeApnsState cfg
makeProvider (WebPush cfg) = WebPushProvider <$> makeWebPushState cfg

dispatch :: (?logEnv :: LogEnv) => Provider -> Notification -> Device -> Text -> IO DispatchResult
dispatch (FcmProvider st) = fcmDispatch st
dispatch (ApnsProvider st) = apnsDispatch st
dispatch (WebPushProvider st) = webPushDispatch st
