{-# LANGUAGE OverloadedStrings #-}

module API where

import API.Util (errorFormatters)
import Control.Concurrent.Async (forConcurrently)
import Control.Concurrent.STM (TVar, atomically, readTVar, writeTVar)
import Control.Monad (when)
import Control.Monad.Trans.Except (runExceptT)
import Data.Aeson (Value (..))
import Data.Aeson.KeyMap qualified as KM
import Data.ByteString.Char8 qualified as BC
import Data.Either (lefts)
import Data.List (partition)
import Data.Map.Strict (Map)
import Data.Map.Strict qualified as Map
import Data.Text (pack)
import Data.Time.Clock (UTCTime, addUTCTime, getCurrentTime)
import Data.Unique (hashUnique, newUnique)
import Katip
import Provider (Provider, dispatch)
import Servant
import Servant.Server.Generic
import Sygnal.Logger (logDebug, logError, logInfo, logWarn, noLeakLog)
import Sygnal.Prelude
import Types

data AppEnv = AppEnv
  { providers :: !(Map AppId Provider)
  , recentNotifs :: !(TVar (Map (Text, Text) UTCTime))
  }

type API :: Type -> Type
data API route = MkAPI
  { health :: route :- "health" :> Get '[JSON] Integer
  , notify
      :: route
        :- "_matrix"
          :> "push"
          :> "v1"
          :> "notify"
          :> ReqBody '[JSON] PushNotification
          :> Post '[JSON] NotifyRes
  }
  deriving stock (Generic)

apiHandlers :: (?logEnv :: LogEnv) => AppEnv -> API AsServer
apiHandlers env =
  MkAPI
    { health = pure 1
    , notify = notify' env
    }

maxDevices :: Int
maxDevices = 100

notify' :: (?logEnv :: LogEnv) => AppEnv -> PushNotification -> Handler NotifyRes
notify' env (PushNotification n) = do
  let total = length (devices n)
      deduped = deduplicateByClientId (providers env) (devices n)
      dedupedCount = length deduped
  when (total > maxDevices) $ do
    runKatipContextT ?logEnv (mempty :: LogContexts) "api"
      $ logWarn
      $ logStr
      $ "Too many devices in request: " <> show total -- CHECK: warning is error? can/should we throw it? if yes implement it
      -- runKatipContextT ?logEnv (mempty :: LogContexts) "api"
      --   $ logInfo
      --   $ logStr
      --   $ "Devices in request: " <> show total <> ", after dedup: " <> show dedupedCount
  results <- liftIO $ forConcurrently deduped $ \device ->
    runExceptT (runHandler' (dispatchDevice env n device))
  let rejected = [pk | Right pks <- results, pk <- pks]
  case lefts results of
    (e : _) -> throwError e
    [] -> pure (NotifyRes rejected)

dispatchDevice :: (?logEnv :: LogEnv) => AppEnv -> Notification -> Device -> Handler [Text]
dispatchDevice env n device = withLog "api" $ do
  reqId <- liftIO (pack . show . hashUnique <$> newUnique)
  katipAddContext (sl "app_id" (device.appId) <> sl "pushkey" (noLeakLog 8 (device.pushkey)) <> sl "req_id" reqId) $ do
    logDebug $ logStr $ "CONTENT_Notification: " <> show n{devices = maskPushkey <$> (n.devices)}
    logInfo $ logStr $ "DEDUP_CHECK event_id=" <> show n.eventId <> " client_id=" <> show (pusherClientId device)
    -- isDup <- liftIO $ checkRecentDup (recentNotifs env) n device
    let isDup = False
    if isDup then do
      logInfo "Skipping duplicate notification (same event+client dispatched recently)"
      pure []
    else do
      case Map.lookup (appId device) (providers env) of
        Nothing -> do
          logWarn "Unknown appId and device rejected"
          pure [pushkey device]
        Just p -> do
          logDebug "Dispatching"
          res <- liftIO (dispatch p n device reqId)
          case res of
            Processed [] -> do
              logInfo "Delivered"
              pure []
            Processed rejected -> do
              logWarn $ logStr $ "Rejected: " <> show (map (noLeakLog 8) rejected)
              pure rejected
            TemporaryFailure (Just retryAfter) -> do
              logWarn $ logStr $ "Temporary failure, retry-after=" <> show retryAfter
              throwError err502{errHeaders = [("Retry-After", BC.pack (show retryAfter))]}
            TemporaryFailure Nothing -> do
              logWarn "Temporary failure"
              throwError err502
            InternalFailure msg -> do
              logError $ logStr $ "Internal failure: " <> msg
              throwError err500

{- | Check if this (event_id, pusher_notification_client_identifier) pair was
dispatched in the last 10 seconds. If not, record it and return False.
Entries older than 10 s are pruned on each check.
-}
checkRecentDup :: TVar (Map (Text, Text) UTCTime) -> Notification -> Device -> IO Bool
checkRecentDup var n device =
  case (n.eventId, pusherClientId device) of
    (Just eid, Just cid) -> do
      now <- getCurrentTime
      atomically $ do
        cache <- readTVar var
        let cutoff = addUTCTime (-10) now
            active = Map.filter (> cutoff) cache
            key = (eid, cid)
        if Map.member key active then do
          writeTVar var active
          pure True
        else do
          writeTVar var (Map.insert key now active)
          pure False
    _ -> pure False

deduplicateByClientId :: Map AppId Provider -> [Device] -> [Device]
deduplicateByClientId provs devs = go [] orderedDevs
 where
  (known, unknown) = partition (\d -> Map.member (appId d) provs) devs
  orderedDevs = known ++ unknown
  go _ [] = []
  go !seen (d : ds) = case pusherClientId d of
    Nothing -> d : go seen ds
    Just cid
      | cid `elem` seen -> go seen ds
      | otherwise -> d : go (cid : seen) ds

-- pusher_notification_client_identifier lives inside default_payload (not at top level of data)
pusherClientId :: Device -> Maybe Text
pusherClientId d = do
  pd <- d.devData
  dp <- pd.defaultPayload
  case KM.lookup "pusher_notification_client_identifier" dp of
    Just (String t) -> Just t
    _ -> Nothing

maskPushkey :: Device -> Device
maskPushkey d = d{pushkey = noLeakLog 8 d.pushkey}

withLog :: (?logEnv :: LogEnv) => Namespace -> KatipContextT Handler a -> Handler a
withLog = runKatipContextT ?logEnv (mempty :: LogContexts)

runApi :: (?logEnv :: LogEnv) => AppEnv -> Application
runApi env =
  serveWithContext
    (Proxy @(ToServantApi API))
    errorFormatters
    (toServant (apiHandlers env))
