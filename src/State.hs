module State where

import Config
import Data.Kind (Constraint)
import Database.Types
import Network.Minio (ConnectInfo)
import Sygnal.Pushkin

data AppSt = MkAppSt
  { config :: Config
  , pushkin :: Pushkin
  }

type AppState :: Constraint
type AppState = (?st :: AppSt)
