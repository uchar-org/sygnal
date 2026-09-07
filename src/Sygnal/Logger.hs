{-# LANGUAGE OverloadedStrings #-}

module Sygnal.Logger
  ( LogFormat (..)
  , initLogging
  , logDebug
  , logInfo
  , logWarn
  , logError
  ) where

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

logDebug :: (KatipContext m) => LogStr -> m ()
logDebug = logFM DebugS

logInfo :: (KatipContext m) => LogStr -> m ()
logInfo = logFM InfoS

logWarn :: (KatipContext m) => LogStr -> m ()
logWarn = logFM WarningS

logError :: (KatipContext m) => LogStr -> m ()
logError = logFM ErrorS
