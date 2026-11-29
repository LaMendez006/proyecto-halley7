{-# LANGUAGE OverloadedStrings #-}

-- | Utilidades mínimas para los CSV de la estación.
--
-- Los archivos son simples: una cabecera y filas separadas por comas.
-- No se soportan comas dentro de campos entre comillas porque los datos
-- recuperados no las usan; si aparecen, se registran como fila corrupta.
module CSV
  ( campos
  , preparar
  , problema
  , pad3
  , pad6
  ) where

import Data.Text (Text)
import qualified Data.Text as T
import Tipos

-- | Separa una línea por comas y limpia espacios de cada campo.
campos :: Text -> [Text]
campos = map T.strip . T.splitOn ","

-- | Salta la cabecera esperada. Si no coincide, la registra como problema
-- y sigue parseando desde la primera línea: nada se descarta en silencio.
preparar :: Fuente -> [Text] -> Text -> ([Problema], [(Int, Text)])
preparar fuente esperado txt =
  case zip [1 ..] (map quitarBOM (T.lines txt)) of
    [] ->
      ([problema fuente 1 Corrupto "archivo vacío" "" Alta], [])
    ((n, primera):resto)
      | esEncabezado esperado primera -> ([], resto)
      | otherwise ->
          ( [ problema fuente n Corrupto
                ("encabezado inesperado; se esperaba: " <> T.intercalate "," esperado)
                primera Media
            ]
          , (n, primera) : resto
          )

esEncabezado :: [Text] -> Text -> Bool
esEncabezado esperado linea =
  map (T.toLower . T.strip) (T.splitOn "," linea) == esperado

quitarBOM :: Text -> Text
quitarBOM = T.dropWhile (== '\xfeff')

-- | Problema con un id determinista a partir de la fuente y la línea.
problema :: Fuente -> Int -> TipoProblema -> Text -> Text -> Severidad -> Problema
problema fuente linea tipo descripcion crudo severidad =
  Problema
    { pId = "prob-" <> fuenteTexto fuente <> "-" <> pad3 linea
    , pFuente = fuente
    , pLinea = linea
    , pTipo = tipo
    , pDescripcion = descripcion
    , pCrudo = crudo
    , pSeveridad = severidad
    , pEvidencia = []
    }

pad3 :: Int -> Text
pad3 n = pad 3 n

pad6 :: Int -> Text
pad6 n = pad 6 n

pad :: Int -> Int -> Text
pad ancho n =
  let s = show n
  in T.pack (replicate (max 0 (ancho - length s)) '0' ++ s)
