module Main (main) where

import Server (run)

main :: IO ()
main = do
  putStrLn "Hello, Notify!"
  run
