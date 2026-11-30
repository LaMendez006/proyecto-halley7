{-# LANGUAGE OverloadedStrings #-}

-- | Parser de temperatura.csv.
--
-- Convierte el epoch a UTC y separa las lecturas de T-ALM y T-EXT. Una
-- fila inválida se conserva como evento corrupto con su texto crudo.
module Parser.Temperatura
  ( parseTemperatura
  ) where

import Data.List (foldl')
import Data.Text (Text)
import qualified Data.Text as T
import Text.Read (readMaybe)
import Tipos
import Hora
import CSV

parseTemperatura :: Text -> ([Problema], [Evento])
parseTemperatura txt =
  let (problemasCabecera, filas) =
        preparar Temperatura ["epoch", "sensor", "celsius"] txt
      (problemas, eventos) = foldl' paso ([], []) filas
  in (problemasCabecera ++ reverse problemas, reverse eventos)

paso :: ([Problema], [Evento]) -> (Int, Text) -> ([Problema], [Evento])
paso (problemas, eventos) (n, crudo) =
  case campos crudo of
    [epochTxt, sensorTxt, celsiusTxt] ->
      case (enteroEpoch epochTxt, sensorDesdeTexto sensorTxt, decimal celsiusTxt) of
        (Just epoch, Just sensor, Just valor) ->
          let eid = idEvento n
              evento = Evento
                { evId = eid
                , evFuente = Temperatura
                , evOrigen = Archivo
                , evLinea = n
                , evHora = Exacta (parseEpoch epoch)
                , evHoraOriginal = T.strip epochTxt
                , evPersonaTexto = Nothing
                , evPersona = Nothing
                , evTipo = LecturaTemperatura sensor valor
                , evEstado = EstadoValido
                , evCrudo = crudo
                }
          in (problemas, evento : eventos)
        _ ->
          corrupto n crudo
            "epoch, sensor o celsius inválido (se esperaba T-ALM o T-EXT)"
            problemas eventos
    _ ->
      corrupto n crudo
        "se esperaban 3 columnas: epoch,sensor,celsius"
        problemas eventos

corrupto
  :: Int
  -> Text
  -> Text
  -> [Problema]
  -> [Evento]
  -> ([Problema], [Evento])
corrupto n crudo motivo problemas eventos =
  let eid = idEvento n
      evento = Evento
        { evId = eid
        , evFuente = Temperatura
        , evOrigen = Archivo
        , evLinea = n
        , evHora = HoraDesconocida
        , evHoraOriginal = T.takeWhile (/= ',') crudo
        , evPersonaTexto = Nothing
        , evPersona = Nothing
        , evTipo = TemperaturaIlegible crudo
        , evEstado = EstadoCorrupto
        , evCrudo = crudo
        }
      p = conEvidencia [eid] $
            problema Temperatura n Corrupto motivo crudo Alta
  in (p : problemas, evento : eventos)

enteroEpoch :: Text -> Maybe Integer
enteroEpoch t = readMaybe (T.unpack (T.strip t))

decimal :: Text -> Maybe Double
decimal t =
  case readMaybe (T.unpack (T.strip t)) of
    Just valor | not (isNaN valor), not (isInfinite valor) -> Just valor
    _                                                        -> Nothing

idEvento :: Int -> Text
idEvento n = "temp-" <> pad6 n

conEvidencia :: [Text] -> Problema -> Problema
conEvidencia ids p = p { pEvidencia = ids }
