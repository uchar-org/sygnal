module Main (main) where

import ApnsPayloadSpec (tests)
import Test.Tasty (defaultMain)

main :: IO ()
main = defaultMain =<< tests
