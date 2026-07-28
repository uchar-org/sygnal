{-# LANGUAGE NoFieldSelectors #-}
{- HLINT ignore "Use newtype instead of data" -}

module Sygnal.Prelude
  ( -- * Types
    Type
  , Constraint
  , Generic
  , Text
  , MonadIO (..)
  , MonadError (..)
  , ToJSON
  , FromJSON

    -- * Application
  , AppSt (..)
  , AppState
  , Config (..)
  ) where

import Config (Config (..))
import Control.Monad.Error.Class (MonadError (..))
import Control.Monad.IO.Class (MonadIO (..))
import Data.Aeson (FromJSON, ToJSON)
import Data.Kind (Constraint, Type)
import Data.Text (Text)
import GHC.Generics (Generic)

data AppSt = MkAppSt
  { config :: Config
  }
type AppState :: Constraint
type AppState = (?st :: AppSt)
