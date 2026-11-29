{-# LANGUAGE OverloadedStrings #-}

-- | Decodificación de los archivos de entrada.
--
-- En Windows, Data.Text.IO.readFile usa la codificación local (CP1252),
-- no UTF-8: los acentos se convierten en dos caracteres y se rompe la
-- identidad ("Valcárcel" deja de coincidir con "valcarcel"). Por eso
-- Main debe leer bytes y decodificarlos explícitamente con este módulo.
module Codificacion
  ( decodificarUtf8
  , decodificarUtf8Lenient
  ) where

import Data.ByteString (ByteString)
import Data.Text (Text)
import qualified Data.Text as T
import Data.Text.Encoding (decodeUtf8', decodeUtf8With)
import Data.Text.Encoding.Error (lenientDecode)

-- | Decodifica UTF-8 y devuelve el error en vez de lanzar una excepción.
decodificarUtf8 :: ByteString -> Either Text Text
decodificarUtf8 bytes =
  case decodeUtf8' bytes of
    Left e  -> Left (T.pack (show e))
    Right t -> Right t

-- | Decodifica UTF-8 reemplazando los bytes inválidos. Se usa solo para
-- conservar el texto crudo de una fuente dañada, nunca para identidad.
decodificarUtf8Lenient :: ByteString -> Text
decodificarUtf8Lenient = decodeUtf8With lenientDecode
