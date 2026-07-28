{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}

module Notify.FCMAuth
  ( ServiceAccount (..)
  , loadServiceAccount
  , getAccessToken
  , AccessToken (..)
  ) where

import Control.Lens (re, (&), (?~), (^.))
import Crypto.JOSE.Compact (encodeCompact)
import Crypto.JOSE.JWK (fromRSA)
import Crypto.JOSE.JWS (Alg (RS256), newJWSHeaderProtected)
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
import Data.Aeson (FromJSON, ToJSON (..), (.:))
import Data.Aeson qualified as Aeson
import Data.Aeson.KeyMap qualified as KeyMap
import Data.ByteString.Lazy qualified as BL
import Data.ByteString.Lazy.Char8 qualified as BLC
import Data.Text (Text)
import Data.Text qualified as T
import Data.Text.Encoding (encodeUtf8)
import Data.Time.Clock (addUTCTime, getCurrentTime)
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
  { saClientEmail :: Text
  , saPrivateKey :: Text
  , saTokenUri :: Text
  }
  deriving (Generic, Show)

instance FromJSON ServiceAccount where
  parseJSON = withObject "ServiceAccount" $ \o -> genericParseJSON defaultOptions{fieldLabelModifier = camelTo2 '_' . (drop 2)} $ Object o

-- instance FromJSON ServiceAccount where
--   parseJSON = Aeson.withObject "ServiceAccount" $ \o ->
--     ServiceAccount
--       <$> o .: "client_email"
--       <*> o .: "private_key"
--       <*> o .: "token_uri"

loadServiceAccount :: FilePath -> IO ServiceAccount
loadServiceAccount path = do
  raw <- BL.readFile path
  either (\x -> fail x) pure (Aeson.eitherDecode raw)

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
            & claimIss ?~ (saClientEmail sa ^. re string)
            & claimAud ?~ Audience [saTokenUri sa ^. re string]
            & claimIat ?~ NumericDate now
            & claimExp ?~ NumericDate exp'
      header = newJWSHeaderProtected RS256
  result <- runJOSE (signJWT jwk header claims)
  either (fail . show) pure (result :: Either JWTError SignedJWT)

-- ---------------------------------------------------------------------
-- Exchanging the assertion for an access token
-- ---------------------------------------------------------------------

newtype AccessToken = AccessToken {unAccessToken :: Text}
  deriving (Show)

data TokenResponse = TokenResponse
  { trAccessToken :: Text
  , trExpiresIn :: Int
  }
  deriving (Generic, Show)

instance FromJSON TokenResponse where
  parseJSON = Aeson.withObject "TokenResponse" $ \o ->
    TokenResponse
      <$> o .: "access_token"
      <*> o .: "expires_in"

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
-- Set to application state
-- ---------------------------------------------------------------------
--
-- > setFcmCreds :: TVar (Maybe (AccessToken, UTCTime)) -> ServiceAccount -> IO AccessToken
-- > setFcmCreds cacheVar sa = do
-- >   now <- getCurrentTime
-- >   cached <- readTVarIO cacheVar
-- >   case cached of
-- >     Just (tok, ex) | ex > now -> pure tok
-- >     _ -> do
-- >       tok <- getAccessToken sa
-- >       ex <- addUTCTime 3300 <$> getCurrentTime
-- >       atomically (writeTVar cacheVar (Just (tok, ex)))
-- >       pure tok
