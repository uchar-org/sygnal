module State where

import Config
import Data.Kind (Constraint)
-- import Network.Minio (ConnectInfo)
import Sygnal.Pushkin
import Types

-- data AppSt = MkAppSt
--   { config :: Config
--   , pushkin :: Pushkin
--   }

data AppSt = MkAppSt { pushkin :: [(AppId, Pushkin)] }

type AppState :: Constraint
type AppState = (?st :: AppSt)
