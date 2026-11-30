{-# LANGUAGE OverloadedStrings #-}

-- | Une los parsers, la validación y la línea de tiempo.
--
-- Es puro: recibe el contenido de los ocho archivos y devuelve eventos,
-- problemas y línea de tiempo. Leer y escribir archivos es trabajo de Main.
module Integrador
  ( Entradas (..)
  , Resultado (..)
  , procesar
  ) where

import Data.Text (Text)
import Tipos
import Referencia (parsePersonal, parseEstacion, construirIdentidad)
import Parser.Tarjetas (parseTarjetas)
import Parser.Presencia (parsePresencia)
import Parser.Temperatura (parseTemperatura)
import Parser.Energia (parseEnergia)
import Parser.Radio (parseRadio)
import Parser.Bitacora (parseBitacora)
import Validacion (validar)
import Timeline (Timeline, construirTimeline)

data Entradas = Entradas
  { eTarjetas    :: Text
  , eRadio       :: Text
  , eEnergia     :: Text
  , ePresencia   :: Text
  , eTemperatura :: Text
  , eBitacora    :: Text
  , ePersonal    :: Text
  , eEstacion    :: Text
  } deriving (Eq, Show)

data Resultado = Resultado
  { rEventos   :: [Evento]
  , rProblemas :: [Problema]
  , rTimeline  :: Timeline
  } deriving (Eq, Show)

procesar :: Entradas -> Resultado
procesar entradas =
  let (problemasPersonal, personas) = parsePersonal (ePersonal entradas)
      (problemasEstacion, _) = parseEstacion (eEstacion entradas)
      tabla = construirIdentidad personas

      (problemasTarjetas, evTarjetas) =
        parseTarjetas tabla (eTarjetas entradas)
      (problemasPresencia, evPresencia) =
        parsePresencia (ePresencia entradas)
      (problemasTemperatura, evTemperatura) =
        parseTemperatura (eTemperatura entradas)
      (problemasEnergia, evEnergia) =
        parseEnergia (eEnergia entradas)
      (problemasRadio, evRadio) =
        parseRadio tabla (eRadio entradas)
      (problemasBitacora, evBitacora) =
        parseBitacora (eBitacora entradas)

      eventos =
        concat
          [ evTarjetas
          , evPresencia
          , evTemperatura
          , evEnergia
          , evRadio
          , evBitacora
          ]

      problemas =
        problemasPersonal
          ++ problemasEstacion
          ++ problemasTarjetas
          ++ problemasPresencia
          ++ problemasTemperatura
          ++ problemasEnergia
          ++ problemasRadio
          ++ problemasBitacora
          ++ validar tabla eventos

      timeline = construirTimeline eventos
  in Resultado
       { rEventos = eventos
       , rProblemas = problemas
       , rTimeline = timeline
       }
