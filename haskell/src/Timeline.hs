{-# LANGUAGE OverloadedStrings #-}

-- | Línea de tiempo única de la noche.
--
-- Los eventos con hora se ordenan por UTC; los que no tienen hora quedan
-- al final, conservados pero sin inventarles una posición. Los eventos
-- corruptos no entran a la línea de tiempo, aunque su problema sí queda
-- registrado. La ventana sin datos usa el corte y el restablecimiento de
-- energía (01:40–02:15); radio reporta el restablecimiento a las 02:23.
module Timeline
  ( Timeline (..)
  , IntervaloSinDatos (..)
  , construirTimeline
  , timelineAJson
  ) where

import Data.Aeson (Value, object, (.=))
import qualified Data.Aeson.Key as Key
import Data.List (foldl', partition, sortOn)
import qualified Data.Map.Strict as M
import Data.Maybe (isJust, listToMaybe)
import Data.Text (Text)
import Data.Time (UTCTime)
import Tipos
import Persona (candidatos)
import Json (eventoAJson, isoUtc)

data IntervaloSinDatos = IntervaloSinDatos
  { isDesde :: UTCTime
  , isHasta :: UTCTime
  , isMotivo :: Text
  } deriving (Eq, Show)

data Timeline = Timeline
  { tlEventos   :: [Evento]
  , tlSinDatos  :: [IntervaloSinDatos]
  , tlPorModulo :: M.Map Modulo [Evento]
  , tlPorPersona :: M.Map PersonaId [Evento]
  } deriving (Eq, Show)

construirTimeline :: [Evento] -> Timeline
construirTimeline eventos =
  let validos = filter esValido eventos
      ordenados = ordenar validos
  in Timeline
       { tlEventos = ordenados
       , tlSinDatos = intervalosSinDatos validos
       , tlPorModulo = agruparPor modulosDeEvento ordenados
       , tlPorPersona = agruparPor personasDeEvento ordenados
       }

esValido :: Evento -> Bool
esValido e =
  evEstado e `elem` [EstadoValido, EstadoSospechoso, EstadoAmbiguo]

ordenar :: [Evento] -> [Evento]
ordenar eventos =
  let (conHora, sinHora) = partition (isJust . horaDe) eventos
  in sortOn (\e -> (horaDe e, evFuente e, evLinea e)) conHora
       ++ sortOn (\e -> (evFuente e, evLinea e)) sinHora

horaDe :: Evento -> Maybe UTCTime
horaDe e =
  case evHora e of
    Exacta t       -> Just t
    Aproximada t _ -> Just t
    HoraDesconocida -> Nothing

-- | La ventana se toma desde energía: 01:40 (corte) hasta 02:15
-- (restablecimiento). Radio reporta 02:23, pero a las 02:20 ya hay
-- presencia otra vez; por eso no se extiende la ventana hasta 02:23.
intervalosSinDatos :: [Evento] -> [IntervaloSinDatos]
intervalosSinDatos eventos =
  case (primero esCorte eventos, primero esRestablecida eventos) of
    (Just corte, Just restablecida) ->
      case (horaDe corte, horaDe restablecida) of
        (Just desde, Just hasta) | desde < hasta ->
          [ IntervaloSinDatos desde hasta
              "Corte de energía: sin tarjetas ni presencia. Energía reporta restablecimiento a las 02:15; radio a las 02:23."
          ]
        _ -> []
    _ -> []

primero :: (Evento -> Bool) -> [Evento] -> Maybe Evento
primero p = listToMaybe . filter p

esCorte :: Evento -> Bool
esCorte e =
  case evTipo e of
    CorteEnergia _ _ -> True
    _                -> False

esRestablecida :: Evento -> Bool
esRestablecida e =
  case evTipo e of
    EnergiaRestablecida -> True
    _                   -> False

modulosDeEvento :: Evento -> [Modulo]
modulosDeEvento e =
  case evTipo e of
    AccesoTarjeta _ _ _ hacia _ -> [hacia]
    ConteoPersonas modulo _     -> [modulo]
    LecturaTemperatura sensor _ -> [moduloDeSensor sensor]
    CorteEnergia modulos _      -> modulos
    ConsumoElectrico pares      -> map fst pares
    MensajeRadio _ _ (Just modulo) _ -> [modulo]
    MensajeRadio _ _ Nothing _       -> []
    _                           -> []

personasDeEvento :: Evento -> [PersonaId]
personasDeEvento e =
  case evPersona e of
    Just persona -> candidatos persona
    Nothing      -> []

agruparPor
  :: Ord k
  => (Evento -> [k])
  -> [Evento]
  -> M.Map k [Evento]
agruparPor claves =
  foldl' agregarEvento M.empty
  where
    agregarEvento mapa evento =
      foldl' (agregarClave evento) mapa (claves evento)

    agregarClave evento mapa clave =
      M.insertWith (flip (++)) clave [evento] mapa

timelineAJson :: Timeline -> Value
timelineAJson timeline =
  object
    [ "eventos"     .= map eventoAJson (tlEventos timeline)
    , "sin_datos"   .= map intervaloAJson (tlSinDatos timeline)
    , "por_modulo"  .= object
        [ Key.fromText (moduloTexto modulo) .= map evId es
        | (modulo, es) <- M.toList (tlPorModulo timeline)
        ]
    , "por_persona" .= object
        [ Key.fromText (personaIdTexto pid) .= map evId es
        | (pid, es) <- M.toList (tlPorPersona timeline)
        ]
    ]

intervaloAJson :: IntervaloSinDatos -> Value
intervaloAJson intervalo =
  object
    [ "desde"  .= isoUtc (isDesde intervalo)
    , "hasta"  .= isoUtc (isHasta intervalo)
    , "motivo" .= isMotivo intervalo
    ]
