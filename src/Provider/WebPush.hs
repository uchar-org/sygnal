{-# LANGUAGE OverloadedStrings #-}

module Provider.WebPush (WebPushState, makeWebPushState, webPushDispatch) where

import Config (WebPushConfig)
import Data.Text (Text)
import Types

newtype WebPushState = WebPushState WebPushConfig

makeWebPushState :: WebPushConfig -> IO WebPushState
makeWebPushState = pure . WebPushState

webPushDispatch :: WebPushState -> Notification -> Device -> Text -> IO DispatchResult
webPushDispatch _st _n _device _reqId =
  pure (InternalFailure "WebPush: not yet implemented")
