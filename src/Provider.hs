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

makeProvider :: LogEnv -> ProviderConfig -> IO Provider
makeProvider le (Gcm cfg) = FcmProvider <$> makeFcmState le cfg
makeProvider le (Apns cfg) = ApnsProvider <$> makeApnsState le cfg
makeProvider _ (WebPush cfg) = WebPushProvider <$> makeWebPushState cfg

dispatch :: Provider -> Notification -> Device -> Text -> IO DispatchResult
dispatch (FcmProvider st) = fcmDispatch st
dispatch (ApnsProvider st) = apnsDispatch st
dispatch (WebPushProvider st) = webPushDispatch st
