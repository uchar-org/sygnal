{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}

module Notify.FCMAuth
  ( ServiceAccount (..)
  , loadServiceAccount
  , getAccessToken
  , AccessToken (..)
  , TokenCache
  , newTokenCache
  , getCachedToken
  ) where

import Control.Concurrent.STM (TVar, atomically, newTVarIO, readTVarIO, writeTVar)
import Control.Lens (re, (&), (?~), (^.))
import Crypto.JOSE.Compact (encodeCompact)
import Crypto.JOSE.JWK (fromRSA)
import Crypto.JOSE.JWS (Alg (RS256), getProtected, newJWSHeader)
import Crypto.JWT
  ( Audience (..)
  , ClaimsSet
  , HasClaimsSet (..)
  , JWTError
  , NumericDate (..)
  , SignedJWT
  , claimAud
  , claimExp
  , claimIat
  , claimIss
  , emptyClaimsSet
  , runJOSE
  , signJWT
  , string
  )
import Data.Aeson
import Data.Aeson qualified as Aeson
import Data.Aeson.KeyMap qualified as KeyMap
import Data.ByteString.Lazy qualified as BL
import Data.ByteString.Lazy.Char8 qualified as BLC
import Data.Text (Text)
import Data.Text qualified as T
import Data.Text.Encoding (encodeUtf8)
import Data.Time.Clock (UTCTime, addUTCTime, getCurrentTime)
import Data.X509 (PrivKey (..))
import Data.X509.Memory (readKeyFileFromMemory)
import GHC.Generics (Generic)
import Network.HTTP.Client
  ( Request (..)
  , httpLbs
  , newManager
  , parseRequest
  , responseBody
  , urlEncodedBody
  )
import Network.HTTP.Client.TLS (tlsManagerSettings)

-- ---------------------------------------------------------------------
-- Loading the service account JSON
-- ---------------------------------------------------------------------

data ServiceAccount = ServiceAccount
  { saClientEmail :: !Text
  , saPrivateKey :: !Text
  , saTokenUri :: !Text
  }
  deriving (Generic, Show)

instance FromJSON ServiceAccount where
  parseJSON = genericParseJSON defaultOptions{fieldLabelModifier = camelTo2 '_' . drop 2}

loadServiceAccount :: FilePath -> IO ServiceAccount
loadServiceAccount path = do
  raw <- BL.readFile path
  either fail pure (Aeson.eitherDecode raw)

-- ---------------------------------------------------------------------
-- FCM claims subtype (adds the non-standard "scope" claim)
-- ---------------------------------------------------------------------

newtype FcmClaims = FcmClaims ClaimsSet

instance HasClaimsSet FcmClaims where
  claimsSet f (FcmClaims cs) = FcmClaims <$> f cs

instance ToJSON FcmClaims where
  toJSON (FcmClaims cs) = case toJSON cs of
    Aeson.Object o -> Aeson.Object (KeyMap.insert "scope" (Aeson.String fcmScope) o)
    v -> v

fcmScope :: Text
fcmScope = "https://www.googleapis.com/auth/firebase.messaging"

-- ---------------------------------------------------------------------
-- Building + signing the assertion JWT
-- ---------------------------------------------------------------------

buildAssertion :: ServiceAccount -> IO SignedJWT
buildAssertion sa = do
  rsaKey <- case readKeyFileFromMemory (encodeUtf8 (saPrivateKey sa)) of
    (PrivKeyRSA k : _) -> pure k
    _ -> fail "no RSA private key found in service account JSON"
  now <- getCurrentTime
  let jwk = fromRSA rsaKey
      exp' = addUTCTime 3600 now
      claims =
        FcmClaims
          $ emptyClaimsSet
            & claimIss
              ?~ (saClientEmail sa ^. re string)
            & claimAud
              ?~ Audience [saTokenUri sa ^. re string]
            & claimIat
              ?~ NumericDate now
            & claimExp
              ?~ NumericDate exp'
      header = newJWSHeader (getProtected, RS256)
  result <- runJOSE (signJWT jwk header claims)
  either (fail . show) pure (result :: Either JWTError SignedJWT)

-- ---------------------------------------------------------------------
-- Exchanging the assertion for an access token
-- ---------------------------------------------------------------------

newtype AccessToken = AccessToken {unAccessToken :: Text}
  deriving (Show)

data TokenResponse = TokenResponse
  { trAccessToken :: !Text
  , trExpiresIn :: !Int
  }
  deriving (Generic, Show)

instance FromJSON TokenResponse where
  parseJSON = genericParseJSON defaultOptions{fieldLabelModifier = camelTo2 '_' . drop 2}

getAccessToken :: ServiceAccount -> IO AccessToken
getAccessToken sa = do
  assertion <- encodeCompact <$> buildAssertion sa
  manager <- newManager tlsManagerSettings
  initReq <- parseRequest (T.unpack (saTokenUri sa))
  let req =
        urlEncodedBody
          [ ("grant_type", "urn:ietf:params:oauth:grant-type:jwt-bearer")
          , ("assertion", BLC.toStrict assertion)
          ]
          initReq{method = "POST"}
  resp <- httpLbs req manager
  case Aeson.eitherDecode (responseBody resp) of
    Left err -> fail ("token exchange failed: " <> err)
    Right tr -> pure (AccessToken (trAccessToken tr))

-- ---------------------------------------------------------------------
-- Token caching
-- ---------------------------------------------------------------------

type TokenCache = TVar (Maybe (AccessToken, UTCTime))

newTokenCache :: IO TokenCache
newTokenCache = newTVarIO Nothing

{- | Return a cached token if still valid (with a 5-min safety margin),
  otherwise fetch a new one and cache it.
-}
getCachedToken :: TokenCache -> ServiceAccount -> IO AccessToken
getCachedToken cacheVar sa = do
  now <- getCurrentTime
  cached <- readTVarIO cacheVar
  case cached of
    Just (tok, expiry) | expiry > now -> pure tok
    _ -> do
      tok <- getAccessToken sa
      expiry <- addUTCTime 3300 <$> getCurrentTime -- cache for 55 min (token lasts 60)
      atomically (writeTVar cacheVar (Just (tok, expiry)))
      pure tok
