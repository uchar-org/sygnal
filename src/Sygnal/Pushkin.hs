module Sygnal.Pushkin where

import Data.Text
import Types

data Pushkin = Pushkin
  { pushkinName :: Text
  , dispatch :: Notification -> Device -> NotificationContext -> IO DispatchResult
  }

newtype PushKey = PushKey Text

data DispatchResult
  = Processed [PushKey]
  | TemporaryFailure (Maybe Int)
  | InternalFailure Text

data NotificationContext = NotificationContext {requestId :: Text}
