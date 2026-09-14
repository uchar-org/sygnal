{-# LANGUAGE OverloadedStrings #-}

module Notify.APNS
  ( ApnsError (..)
  , ApnsPriority (..)
  , ApnsPushType (..)
  , ApnsJwt (..)
  , ApnsRequest (..)
  , ApnsConn
  , loadP8Key
  , getCachedJwt
  , newApnsConn
  , sendApns
  , apnsHost
  ) where

import Control.Concurrent (forkIO, threadDelay)
import Control.Concurrent.Async (replicateConcurrently_)
import Control.Concurrent.STM (TQueue, TVar, atomically, newTQueueIO, readTQueue, writeTQueue)
import Control.Concurrent.STM qualified as STM
import Control.Exception qualified as E
import Control.Lens (Lens', lens, (&), (.~))
import Control.Monad (forever, replicateM_)
import Crypto.Hash (SHA256 (..))
import Crypto.Number.Serialize (i2ospOf_)
import Crypto.PubKey.ECC.ECDSA qualified as ECDSA
import Crypto.PubKey.ECC.Types (getCurveByName)
import Data.Aeson (decode, encode, object, (.:), (.=))
import Data.Aeson.Types (parseMaybe)
import Data.ByteArray.Encoding (Base (..), convertToBase)
import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.ByteString.Builder qualified as Builder
import Data.ByteString.Lazy qualified as BL
import Data.IORef (IORef, newIORef, readIORef, writeIORef)
import Data.Maybe (listToMaybe)
import Data.Text (Text)
import Data.Text qualified as T
import Data.Text.Encoding (decodeUtf8, encodeUtf8)
import Data.Time.Clock (UTCTime, addUTCTime, getCurrentTime)
import Data.Time.Clock.POSIX (utcTimeToPOSIXSeconds)
import Data.X509 (PrivKey (..), PrivKeyEC (..))
import Data.X509.CertificateStore (CertificateStore)
import Data.X509.Memory (readKeyFileFromMemory)
import Network.HTTP.Types (methodPost, statusCode)
import Network.HTTP2.Client
import Network.Socket qualified as Net
import Network.TLS
  ( ClientHooks (onSuggestALPN)
  , ClientParams (clientHooks, clientShared, clientSupported)
  , Shared (sharedCAStore)
  , Supported (supportedCiphers, supportedVersions)
  )
import Network.TLS qualified as TLS
import Network.TLS.Extra.Cipher (ciphersuite_strong)
import System.X509 (getSystemCertificateStore)

data ApnsError
  = ApnsBadDeviceToken
  | ApnsUnregistered
  | ApnsRateLimit
  | ApnsServerError Int (Maybe Text)
  | ApnsNetworkError Text
  deriving (Show)

data ApnsPriority = ApnsHigh | ApnsLow

data ApnsPushType = ApnsPushAlert | ApnsPushBackground | ApnsPushVoip

data ApnsJwt = ApnsJwt
  { jwtToken :: !Text
  , jwtExpiry :: !UTCTime
  }

data ApnsRequest = ApnsRequest
  { sandbox :: !Bool
  , privKey :: !ECDSA.PrivateKey
  , jwtCache :: !(TVar (Maybe ApnsJwt))
  , keyId :: !Text
  , teamId :: !Text
  , topic :: !Text
  , priority :: !ApnsPriority
  , pushType :: !ApnsPushType
  , token :: !Text
  , payload :: !BL.ByteString
  , collapseKey :: !(Maybe Text) -- collapse_key https://github.com/Fatal1ty/aioapns/blob/master/aioapns/common.py#L27
  }

-- Persistent connection

data ApnsJob = ApnsJob
  { jobRequest :: !Request
  , jobReply :: !(STM.TMVar (Either ApnsError ()))
  }

newtype ApnsConn = ApnsConn (TQueue ApnsJob)

newApnsConn :: String -> IO ApnsConn
newApnsConn host = do
  q <- newTQueueIO
  replicateM_ numConns $ forkIO (connWorker q)
  pure (ApnsConn q)
 where
  numConns = 4
  streamsPerConn = 64

  connWorker q = forever do
    E.catch (runSession q) (\(_ :: E.SomeException) -> pure ())
    threadDelay 100_000

  runSession q =
    withApnsConn host $ \sendRequest _aux ->
      replicateConcurrently_ streamsPerConn (streamSlot sendRequest q)

  streamSlot sendRequest q = forever $ E.mask $ \restore -> do
    job <- restore $ atomically (readTQueue q)
    result <- E.try $ restore $ sendRequest job.jobRequest classifyResponse
    case result of
      Left (e :: E.SomeException) -> do
        atomically (STM.putTMVar job.jobReply (Left (ApnsNetworkError (T.pack (show e)))))
        E.throwIO e
      Right x ->
        atomically (STM.putTMVar job.jobReply x)

-- ---------------------------------------------------------------------
-- Key loading
-- ---------------------------------------------------------------------

-- | Load an EC private key from an Apple .p8 file (PKCS#8 PEM).
loadP8Key :: FilePath -> IO ECDSA.PrivateKey
loadP8Key path = do
  pem <- BS.readFile path
  case readKeyFileFromMemory pem of
    (PrivKeyEC (PrivKeyEC_Named name d) : _) ->
      pure ECDSA.PrivateKey{ECDSA.private_curve = getCurveByName name, ECDSA.private_d = d}
    (PrivKeyEC _ : _) ->
      fail "Notify.APNS: only named-curve EC keys are supported"
    _ ->
      fail "Notify.APNS: no EC private key found in .p8 file"

buildJwt :: ECDSA.PrivateKey -> Text -> Text -> IO ApnsJwt
buildJwt privKey keyId teamId = do
  now <- getCurrentTime
  let hdr =
        b64url
          $ BL.toStrict
          $ encode
          $ object ["alg" .= ("ES256" :: Text), "kid" .= keyId]
      pay =
        b64url
          $ BL.toStrict
          $ encode
          $ object ["iss" .= teamId, "iat" .= (floor (utcTimeToPOSIXSeconds now) :: Int)]
      msg = hdr <> "." <> pay
  sig <- signES256 privKey msg
  pure
    ApnsJwt
      { jwtToken = decodeUtf8 (msg <> "." <> b64url sig)
      , jwtExpiry = addUTCTime 3300 now -- 45 min; tokens are valid 60 min
      }

-- | ECDSA-P256-SHA256 signature in JWT wire format: 32-byte r || 32-byte s.
signES256 :: ECDSA.PrivateKey -> ByteString -> IO ByteString
signES256 key msg = do
  sig <- ECDSA.sign key SHA256 msg
  pure $ i2ospOf_ 32 (ECDSA.sign_r sig) <> i2ospOf_ 32 (ECDSA.sign_s sig)

b64url :: ByteString -> ByteString
b64url = convertToBase Base64URLUnpadded

-- | Return a cached token if still valid, otherwise mint and cache a fresh one.
getCachedJwt :: TVar (Maybe ApnsJwt) -> ECDSA.PrivateKey -> Text -> Text -> IO Text
getCachedJwt cacheVar privKey keyId teamId = do
  now <- getCurrentTime
  STM.readTVarIO cacheVar >>= \case
    Just j | jwtExpiry j > now -> pure (jwtToken j)
    _ -> do
      j <- buildJwt privKey keyId teamId
      atomically (STM.writeTVar cacheVar (Just j))
      pure (jwtToken j)

-- HTTP/2 send

-- | Enqueue a notification on the persistent APNs connection and wait for the result.
sendApns :: ApnsConn -> ApnsRequest -> IO (Either ApnsError ())
sendApns (ApnsConn q) req = do
  tok <- getCachedJwt req.jwtCache req.privKey req.keyId req.teamId
  now <- getCurrentTime
  let path = "/3/device/" <> encodeUtf8 req.token
      pushTypeHdr = case req.pushType of
        ApnsPushAlert -> "alert" :: ByteString
        ApnsPushBackground -> "background"
        ApnsPushVoip -> "voip"
      topicHdr = case req.pushType of
        ApnsPushVoip -> encodeUtf8 (req.topic <> ".voip")
        _ -> encodeUtf8 req.topic
      prioHdr = case req.pushType of
        ApnsPushVoip -> "10" :: ByteString
        ApnsPushBackground -> "5"
        ApnsPushAlert -> case req.priority of
          ApnsHigh -> "10"
          ApnsLow -> "5"
      -- VoIP: deliver immediately or drop (stale call is useless).
      -- Alert+high: retry for 24 h if device is briefly offline.
      -- Everything else: try once.
      expiryHdr = case req.pushType of
        ApnsPushAlert
          | ApnsHigh <- req.priority ->
              encodeUtf8 $ T.pack $ show (floor (utcTimeToPOSIXSeconds now) + 86400 :: Int)
        _ -> "0"
      collapseHdr = case req.collapseKey of
        Just cid -> [("apns-collapse-id", encodeUtf8 cid)]
        Nothing -> []
      hdrs =
        [ ("authorization", "bearer " <> encodeUtf8 tok)
        , ("apns-topic", topicHdr)
        , ("apns-priority", prioHdr)
        , ("apns-push-type", pushTypeHdr)
        , ("apns-expiration", expiryHdr)
        , ("content-type", "application/json")
        ]
          <> collapseHdr
      httpReq = requestBuilder methodPost path hdrs (Builder.lazyByteString req.payload)
  replyVar <- STM.newEmptyTMVarIO
  atomically $ writeTQueue q ApnsJob{jobRequest = httpReq, jobReply = replyVar}
  atomically (STM.takeTMVar replyVar)

apnsHost :: Bool -> String
apnsHost True = "api.sandbox.push.apple.com"
apnsHost False = "api.push.apple.com"

-- | TLS+HTTP/2 to APNs and run a client action.
withApnsConn :: String -> Client a -> IO a
withApnsConn host client = do
  let hints = Net.defaultHints{Net.addrSocketType = Net.Stream}
  addrs <- Net.getAddrInfo (Just hints) (Just host) (Just "443")
  addr <- maybe (fail "APNS: DNS returned no addresses") pure (listToMaybe addrs)
  E.bracket
    (Net.socket (Net.addrFamily addr) Net.Stream Net.defaultProtocol)
    Net.close
    $ \sock -> do
      Net.connect sock (Net.addrAddress addr)
      ctx <- setupTls host sock
      bufRef <- newIORef BS.empty
      -- allocSimpleConfig' provides the write buffer, timeout manager, and
      -- sock address we override only send/recv to go through TLS.
      E.bracket
        (allocSimpleConfig' sock 4096 30_000_000)
        (\cfg -> freeSimpleConfig cfg >> TLS.contextClose ctx)
        $ \cfg -> do
          let tlsCfg =
                cfg
                  { confSendAll = TLS.sendData ctx . BL.fromStrict
                  , confReadN = tlsReadN ctx bufRef
                  }
              cliCfg =
                defaultClientConfig
                  { scheme = "https"
                  , authority = host -- Authority = String
                  }
          run cliCfg tlsCfg client

setupTls :: String -> Net.Socket -> IO TLS.Context
setupTls host sock = do
  caStore <- getSystemCertificateStore
  let params =
        TLS.defaultParamsClient host (BS.pack (map (fromIntegral . fromEnum) host))
          & tlsSupported . tlsVersions .~ [TLS.TLS13, TLS.TLS12]
          & tlsSupported . tlsCiphers .~ ciphersuite_strong
          & tlsShared . tlsCAStore .~ caStore
          & tlsHooks . tlsALPN .~ pure (Just ["h2"])
  ctx <- TLS.contextNew sock params
  TLS.handshake ctx
  pure ctx

tlsSupported :: Lens' TLS.ClientParams TLS.Supported
tlsSupported = lens TLS.clientSupported (\p v -> p{clientSupported = v})

tlsShared :: Lens' TLS.ClientParams TLS.Shared
tlsShared = lens TLS.clientShared (\p v -> p{clientShared = v})

tlsHooks :: Lens' TLS.ClientParams TLS.ClientHooks
tlsHooks = lens TLS.clientHooks (\p v -> p{clientHooks = v})

tlsVersions :: Lens' TLS.Supported [TLS.Version]
tlsVersions = lens TLS.supportedVersions (\s v -> s{supportedVersions = v})

tlsCiphers :: Lens' TLS.Supported [TLS.Cipher]
tlsCiphers = lens TLS.supportedCiphers (\s v -> s{supportedCiphers = v})

tlsCAStore :: Lens' TLS.Shared CertificateStore
tlsCAStore = lens TLS.sharedCAStore (\sh v -> sh{sharedCAStore = v})

tlsALPN :: Lens' TLS.ClientHooks (IO (Maybe [ByteString]))
tlsALPN = lens TLS.onSuggestALPN (\h v -> h{onSuggestALPN = v})

-- | Read exactly @n@ bytes, buffering any leftover from partial TLS records.
tlsReadN :: TLS.Context -> IORef ByteString -> Int -> IO ByteString
tlsReadN ctx bufRef = go
 where
  go 0 = pure BS.empty
  go n = do
    buf <- readIORef bufRef
    if BS.null buf
      then TLS.recvData ctx >>= consume n
      else consume n buf
  consume n chunk
    | BS.length chunk >= n = do
        let (taken, rest) = BS.splitAt n chunk
        writeIORef bufRef rest
        pure taken
    | otherwise = do
        writeIORef bufRef BS.empty
        rest <- go (n - BS.length chunk)
        pure (chunk <> rest)

classifyResponse :: Response -> IO (Either ApnsError ())
classifyResponse rsp = do
  let mCode = statusCode <$> responseStatus rsp
  case mCode of
    Just 200 -> pure (Right ())
    Just 410 -> pure (Left ApnsUnregistered)
    Just 429 -> pure (Left ApnsRateLimit)
    Just s -> do
      body <- readBody rsp
      let reason = decode (BL.fromStrict body) >>= parseMaybe (.: "reason")
      pure . Left $ case (reason :: Maybe Text) of
        Just "BadDeviceToken" -> ApnsBadDeviceToken
        Just "Unregistered" -> ApnsUnregistered
        r -> ApnsServerError s r
    Nothing -> pure (Left (ApnsNetworkError "no HTTP status in response"))

readBody :: Response -> IO ByteString
readBody rsp = loop []
 where
  loop acc = do
    chunk <- getResponseBodyChunk rsp
    if BS.null chunk
      then pure (BS.concat (reverse acc))
      else loop (chunk : acc)
