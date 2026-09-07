{-# LANGUAGE OverloadedStrings #-}

module Sygnal.Logger
  ( LogFormat (..)
  , initLogging
  , logDebug
  , logInfo
  , logWarn
  , logError
  ) where

import Data.Text (Text)
import Katip
import System.IO (stdout)

data LogFormat = Json | Stdout deriving stock (Eq, Show)

initLogging :: Environment -> LogFormat -> IO LogEnv
initLogging env fmt = do
  scribe <- case fmt of
    Json -> mkHandleScribeWithFormatter jsonFormat ColorIfTerminal stdout (permitItem DebugS) V3
    Stdout -> mkHandleScribe ColorIfTerminal stdout (permitItem DebugS) V3
  le <- initLogEnv "sygnal" env
  registerScribe "stdout" scribe defaultScribeSettings le

logDebug :: (?logEnv :: LogEnv) => Namespace -> Text -> IO ()
logDebug ns msg = runKatipContextT ?logEnv (mempty :: LogContexts) ns $ logFM DebugS (ls msg)

logInfo :: (?logEnv :: LogEnv) => Namespace -> Text -> IO ()
logInfo ns msg = runKatipContextT ?logEnv (mempty :: LogContexts) ns $ logFM InfoS (ls msg)

logWarn :: (?logEnv :: LogEnv) => Namespace -> Text -> IO ()
logWarn ns msg = runKatipContextT ?logEnv (mempty :: LogContexts) ns $ logFM WarningS (ls msg)

logError :: (?logEnv :: LogEnv) => Namespace -> Text -> IO ()
logError ns msg = runKatipContextT ?logEnv (mempty :: LogContexts) ns $ logFM ErrorS (ls msg)
