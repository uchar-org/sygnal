{-# LANGUAGE AllowAmbiguousTypes #-}
{-# LANGUAGE PatternSynonyms #-}
{-# LANGUAGE RequiredTypeArguments #-}
{-# LANGUAGE ScopedTypeVariables #-}
{-# LANGUAGE TypeApplications #-}
{-# LANGUAGE TypeFamilies #-}
{-# LANGUAGE UndecidableInstances #-}
{-# LANGUAGE OverloadedStrings #-}

module API.Util
  ( -- * Servant error formatters
    errorFormatters

    -- * UVerb handler monad
  , UVerbT
  , runUVerbT
  , throwUVerb

    -- * Success responses
  , Ok
  , OctetOk
  , JsonOk
  , pattern MkOk

    -- * Error responses
  , ErrorResponse (..)
  , InternalError
  , BadRequestError
  , NotFoundError

    -- * Error message conversion
  , ToErrorMessage (..)
  , mkError
  , throwApi

    -- * Type families
  , ErrorOf
  , StatusOf'
  )
where

import Conduit (MonadThrow)
import Control.Monad.Except (ExceptT (..))
import Control.Monad.Trans (MonadTrans (..))
import Control.Monad.Trans.Except (runExceptT)
import Data.Aeson (ToJSON (..), encode, object, (.=))
import GHC.TypeLits (Nat)
import Network.HTTP.Media qualified as HTTPMedia
import Network.HTTP.Types qualified as HTTP
import Sygnal.Prelude
import Servant

----------------------- Servant error formatters ------------------

errorFormatters :: Context '[ErrorFormatters]
errorFormatters = customFormatters :. EmptyContext

customFormatters :: ErrorFormatters
customFormatters =
  defaultErrorFormatters
    { bodyParserErrorFormatter = bodyParserErrorFormatter'
    }

bodyParserErrorFormatter' :: ErrorFormatter
bodyParserErrorFormatter' _ _ _ =
  ServerError
    { errHTTPCode = HTTP.statusCode HTTP.status400
    , errReasonPhrase = ""
    , errBody = ""
    , errHeaders = [(HTTP.hContentType, HTTPMedia.renderHeader (Servant.contentType (Proxy @Servant.JSON)))]
    }

----------------------- UVerb handler monad ------------------

type UVerbT :: [Type] -> (Type -> Type) -> Type -> Type
newtype UVerbT xs m a = UVerbT {unUVerbT :: ExceptT (Union xs) m a}
  deriving newtype (Applicative, Functor, Monad, MonadIO, MonadTrans)

instance (MonadError e m) => MonadError e (UVerbT xs m) where
  throwError = lift . throwError
  catchError (UVerbT act) h =
    UVerbT
      $ ExceptT
      $ runExceptT act `catchError` (runExceptT . unUVerbT . h)

-- | Run 'UVerbT', applying 'respond' so handlers can use plain 'return'.
runUVerbT :: (HasStatus x, IsMember x xs, Monad m, MonadThrow m) => UVerbT xs m x -> m (Union xs)
runUVerbT (UVerbT act) = either id id <$> runExceptT (act >>= respond)

-- | Short-circuit 'UVerbT', immediately returning one of the response types.
throwUVerb :: (HasStatus x, IsMember x xs, Monad m) => x -> UVerbT xs m a
throwUVerb = UVerbT . ExceptT . fmap Left . respond

-------------------------- Success responses --------------------------

type Ok a = WithStatus 200 a

type OctetOk a = Ok a

type JsonOk a = Ok a

pattern MkOk :: a -> Ok a
pattern MkOk a = WithStatus a

-------------------------- Error responses --------------------------

{- | Typed error response with HTTP status at the type level.

JSON shape: @{ "code": "...", "message": "...", "details": ... }@
-}
type ErrorResponse :: Nat -> Type -> Type
data ErrorResponse status a = MkErrorResponse
  { errorCode :: !Text
  , errorMessage :: !Text
  , errorDetails :: !(Maybe a)
  }
  deriving stock (Eq, Generic, Show)

instance (ToJSON a) => ToJSON (ErrorResponse status a) where
  toJSON e =
    object
      [ "code" .= e.errorCode
      , "message" .= e.errorMessage
      , "details" .= e.errorDetails
      ]

instance HasStatus (ErrorResponse 400 a) where type StatusOf (ErrorResponse 400 a) = 400

instance HasStatus (ErrorResponse 404 a) where type StatusOf (ErrorResponse 404 a) = 404

instance HasStatus (ErrorResponse 500 a) where type StatusOf (ErrorResponse 500 a) = 500

instance (ToJSON a) => MimeRender JSON (ErrorResponse status a) where
  mimeRender _ = encode

-- | Errors always render as JSON regardless of the @Accept@ header.
instance (ToJSON a) => MimeRender OctetStream (ErrorResponse status a) where
  mimeRender _ = encode

type InternalError a = ErrorResponse 500 a

type BadRequestError a = ErrorResponse 400 a

type NotFoundError a = ErrorResponse 404 a

-- | Convert a domain error type to API response fields.
class ToErrorMessage e where
  toErrorMessage :: e -> Text
  toErrorCode :: e -> Text
  toErrorCode _ = "ERROR"

mkError :: (ToErrorMessage e) => e -> ErrorResponse status e
mkError e =
  MkErrorResponse
    { errorCode = toErrorCode e
    , errorMessage = toErrorMessage e
    , errorDetails = Just e
    }

type family ErrorOf (resp :: Type) :: Type where
  ErrorOf (ErrorResponse status e) = e

type family StatusOf' (resp :: Type) :: Nat where
  StatusOf' (ErrorResponse status e) = status

{- | Throw a typed error in 'UVerbT'. The response type is a required type argument.

> throwApi (NotFoundError MyError) ResourceNotFound
-}
throwApi
  :: forall (resp :: Type)
  ->forall xs m a
   . ( HasStatus resp
     , IsMember resp xs
     , Monad m
     , ToErrorMessage (ErrorOf resp)
     , resp ~ ErrorResponse (StatusOf' resp) (ErrorOf resp)
     )
  => ErrorOf resp -> UVerbT xs m a
throwApi t (e :: ErrorOf t) = throwUVerb @t (mkError e)
