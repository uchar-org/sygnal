{-# LANGUAGE OverloadedStrings #-}

module API.Util (errorFormatters) where

import Network.HTTP.Media qualified as HTTPMedia
import Network.HTTP.Types qualified as HTTP
import Servant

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
