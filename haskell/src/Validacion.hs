{-# LANGUAGE OverloadedStrings #-}

-- | Contradicciones entre fuentes.
--
-- No modifica los eventos: agrega problemas que citan los ids de las
-- evidencias que se contradicen. La ventana sin datos del apagón se
-- construye en la línea de tiempo, no aquí.
module Validacion
  ( validar
  ) where

import Data.Maybe (catMaybes, listToMaybe)
import Data.Text (Text)
import qualified Data.Text as T
import Tipos
import Persona
import CSV (pad3)

-- | Compara los eventos ya parseados y devuelve los problemas nuevos.
validar :: TablaIdentidad -> [Evento] -> [Problema]
validar tabla eventos =
  catMaybes [problemaCorte, problemaRestablecimiento, problemaRad]
    ++ problemasPermisos
  where
    problemaCorte =
      case ( primero esCorte eventos
           , primero (esRadioCon "se fue la luz") eventos
           , primero (esBitacoraCon "sin luz") eventos
           ) of
        (Just corte, Just radio, Just bitacora) ->
          Just $ problemaValidacion 1 Energia
            "El corte de energía aparece a las 01:40 en energía, 01:47 en radio y 01:50 aprox. en la bitácora."
            [corte, radio, bitacora]
        _ -> Nothing

    problemaRestablecimiento =
      case ( primero esRestablecida eventos
           , primero (esRadioCon "volvio la energia") eventos
           ) of
        (Just energia, Just radio) ->
          Just $ problemaValidacion 2 Energia
            "El restablecimiento aparece a las 02:15 en energía y a las 02:23 en radio."
            [energia, radio]
        _ -> Nothing

    problemaRad =
      case ( primero esCorteConBaterias eventos
           , primero (esRadioCon "sin luz") eventos
           ) of
        (Just energia, Just radio) ->
          Just $ problemaValidacion 3 Energia
            "Energía dice que RAD sigue con baterías, pero radio reporta que sigue sin luz."
            [energia, radio]
        _ -> Nothing

    problemasPermisos =
      [ problemaValidacion (4 + i) (evFuente e)
          ("Acceso concedido sin permiso: "
           <> personaIdTexto pid <> " en " <> puertaTexto puerta <> ".")
          [e]
      | (i, e) <- zip [0 ..] eventos
      , Just (pid, puerta) <- [accesoConcedido e]
      , not (tieneAcceso tabla pid puerta)
      ]

primero :: (Evento -> Bool) -> [Evento] -> Maybe Evento
primero p = listToMaybe . filter p

esCorte :: Evento -> Bool
esCorte e =
  case evTipo e of
    CorteEnergia _ _ -> True
    _                -> False

esCorteConBaterias :: Evento -> Bool
esCorteConBaterias e =
  case evTipo e of
    CorteEnergia _ (Just nota) -> contiene "bateria" nota
    _                          -> False

esRestablecida :: Evento -> Bool
esRestablecida e =
  case evTipo e of
    EnergiaRestablecida -> True
    _                   -> False

esRadioCon :: Text -> Evento -> Bool
esRadioCon frase e =
  case evTipo e of
    MensajeRadio _ mensaje _ _ -> contiene frase mensaje
    _                          -> False

esBitacoraCon :: Text -> Evento -> Bool
esBitacoraCon frase e =
  case evTipo e of
    NotaBitacora nota _ _ -> contiene frase nota
    _                     -> False

accesoConcedido :: Evento -> Maybe (PersonaId, Puerta)
accesoConcedido e =
  case (evTipo e, evPersona e) of
    (AccesoTarjeta _ puerta _ _ Concedido, Just (Conocida pid)) ->
      Just (pid, puerta)
    _ -> Nothing

contiene :: Text -> Text -> Bool
contiene aguja texto =
  normalizarNombre aguja `T.isInfixOf` normalizarNombre texto

problemaValidacion :: Int -> Fuente -> Text -> [Evento] -> Problema
problemaValidacion n fuente descripcion evidencias =
  Problema
    { pId = "prob-validacion-" <> pad3 n
    , pFuente = fuente
    , pLinea = maybe 0 evLinea (listToMaybe evidencias)
    , pTipo = Contradiccion
    , pDescripcion = descripcion
    , pCrudo = T.intercalate " | " (map evCrudo evidencias)
    , pSeveridad = Alta
    , pEvidencia = map evId evidencias
    }
