{-# LANGUAGE OverloadedStrings #-}

module Provider.APNS (ApnsState, makeApnsState, apnsDispatch) where

import Config (ApnsConfig)
import Data.Text (Text)
import Types

-- will hold HTTP/2 connection + JWT signing key once implemented.
newtype ApnsState = ApnsState ApnsConfig

makeApnsState :: ApnsConfig -> IO ApnsState
makeApnsState = pure . ApnsState

apnsDispatch :: ApnsState -> Notification -> Device -> Text -> IO DispatchResult
apnsDispatch _st _n _device _reqId =
  pure (InternalFailure "APNS: not yet implemented")
