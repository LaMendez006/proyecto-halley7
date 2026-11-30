{-# LANGUAGE OverloadedStrings #-}

-- | Serialización al contrato que recibe Java en POST /evidencia.
--
-- El formato real es el de Lote.java y db/schema.sql, no el borrador del
-- enunciado: persona_texto, persona_id, ts_precision, ts_margen_min,
-- ts_original, datos y crudo son obligatorios o esperados por Java.
module Json
  ( eventoAJson
  , problemaAJson
  , loteAJson
  , eventosAJson
  , problemasAJson
  , tipoEventoTexto
  , datosEvento
  , isoUtc
  ) where

import Control.Applicative ((<|>))
import Data.Aeson (Value, object, (.=))
import qualified Data.Aeson.Key as Key
import Data.Aeson.Types (Pair)
import Data.Text (Text)
import qualified Data.Text as T
import Data.Time (UTCTime, defaultTimeLocale, formatTime)
import Tipos

-- | Un evento con exactamente los campos que lee Lote.java.
eventoAJson :: Evento -> Value
eventoAJson e =
  object
    [ "id"           .= evId e
    , "fuente"       .= fuenteTexto (evFuente e)
    , "origen"       .= origenTexto (evOrigen e)
    , "linea"        .= evLinea e
    , "tipo"         .= tipoEventoTexto (evTipo e)
    , "persona_texto" .= personaTexto e
    , "persona_id"   .= personaIdJson (evPersona e)
    , "tarjeta"      .= tarjetaDeEvento e
    , "modulo"       .= moduloDeEvento (evTipo e)
    , "puerta"       .= puertaDeEvento (evTipo e)
    , "ts_utc"       .= horaJson (evHora e)
    , "ts_precision" .= precisionTexto (evHora e)
    , "ts_margen_min" .= margenMin (evHora e)
    , "ts_original"  .= evHoraOriginal e
    , "estado"       .= estadoTexto (evEstado e)
    , "datos"        .= datosEvento (evTipo e)
    , "crudo"        .= evCrudo e
    ]

-- | Un problema con la forma que espera Java. 'evidencia' es la lista de
-- ids que lo sustentan (vacía si el problema es de una fuente de referencia).
problemaAJson :: Problema -> Value
problemaAJson p =
  object
    [ "id"          .= pId p
    , "fuente"      .= fuenteTexto (pFuente p)
    , "linea"       .= pLinea p
    , "tipo"        .= tipoProblemaTexto (pTipo p)
    , "descripcion" .= pDescripcion p
    , "crudo"       .= pCrudo p
    , "severidad"   .= severidadTexto (pSeveridad p)
    , "evidencia"   .= pEvidencia p
    ]

-- | El cuerpo completo de POST /evidencia.
loteAJson :: [Evento] -> [Problema] -> Value
loteAJson eventos problemas =
  object
    [ "eventos"   .= eventosAJson eventos
    , "problemas" .= problemasAJson problemas
    ]

eventosAJson :: [Evento] -> [Value]
eventosAJson = map eventoAJson

problemasAJson :: [Problema] -> [Value]
problemasAJson = map problemaAJson

-- ---------------------------------------------------------------------
-- Campos derivados del tipo de evento
-- ---------------------------------------------------------------------

tipoEventoTexto :: TipoEvento -> Text
tipoEventoTexto (AccesoTarjeta _ _ _ _ _) = "acceso_tarjeta"
tipoEventoTexto (AccesoIlegible _)        = "acceso_tarjeta"
tipoEventoTexto (ConteoPersonas _ _)      = "conteo_personas"
tipoEventoTexto (PresenciaIlegible _)     = "conteo_personas"
tipoEventoTexto PresenciaSinEnergia       = "presencia_sin_energia"
tipoEventoTexto (LecturaTemperatura _ _)  = "lectura_temperatura"
tipoEventoTexto (TemperaturaIlegible _)   = "lectura_temperatura"
tipoEventoTexto (EnergiaIlegible _)       = "consumo_electrico"
tipoEventoTexto (CorteEnergia _ _)        = "corte_energia"
tipoEventoTexto EnergiaRestablecida       = "energia_restablecida"
tipoEventoTexto (ConsumoElectrico _)      = "consumo_electrico"
tipoEventoTexto (MensajeRadio _ _ _ _)    = "mensaje_radio"
tipoEventoTexto (NotaBitacora _ _ _)      = "nota_bitacora"

-- | El objeto JSONB 'datos' de cada tipo de evento.
datosEvento :: TipoEvento -> Value
datosEvento (AccesoTarjeta _ _ desde hacia resultado) =
  object
    [ "desde"     .= moduloTexto desde
    , "hacia"     .= moduloTexto hacia
    , "resultado" .= resultadoTexto resultado
    ]
datosEvento (AccesoIlegible crudo) =
  object
    [ "motivo" .= ("registro de acceso ilegible" :: Text)
    , "texto"  .= crudo
    ]
datosEvento (ConteoPersonas _ personas) =
  object ["personas" .= personas]
datosEvento (PresenciaIlegible crudo) =
  object
    [ "motivo" .= ("registro de presencia ilegible" :: Text)
    , "texto"  .= crudo
    ]
datosEvento PresenciaSinEnergia =
  object
    [ "motivo"          .= ("SIN_ENERGIA" :: Text)
    , "modulo_original" .= ("*" :: Text)
    ]
datosEvento (LecturaTemperatura sensor valor) =
  object
    [ "sensor"  .= sensorTexto sensor
    , "celsius" .= valor
    ]
datosEvento (TemperaturaIlegible crudo) =
  object
    [ "motivo" .= ("registro de temperatura ilegible" :: Text)
    , "texto"  .= crudo
    ]
datosEvento (EnergiaIlegible crudo) =
  object
    [ "motivo" .= ("registro de energía ilegible" :: Text)
    , "texto"  .= crudo
    ]
datosEvento (CorteEnergia afectados nota) =
  object
    [ "afecta" .= map moduloTexto afectados
    , "nota"   .= nota
    ]
datosEvento EnergiaRestablecida =
  object []
datosEvento (ConsumoElectrico consumos) =
  object
    [ Key.fromText (moduloTexto modulo) .= valor
    | (modulo, valor) <- consumos
    ]
datosEvento (MensajeRadio _ texto _ menciones) =
  object
    [ "texto"     .= texto
    , "menciones" .= map mencionAJson menciones
    ]
datosEvento (NotaBitacora texto perdida menciones) =
  object $
    [ "texto"     .= texto
    , "menciones" .= map mencionAJson menciones
    ] ++ datosPerdida perdida

datosPerdida :: Maybe DatoPerdida -> [Pair]
datosPerdida Nothing = []
datosPerdida (Just (DatoPerdida tarjeta desde)) =
  [ "tarjeta_perdida" .= tarjetaTexto tarjeta
  , "perdida_desde"   .= isoUtc desde
  ]

mencionAJson :: Mencion -> Value
mencionAJson m =
  object
    [ "persona_texto" .= mPersonaTexto m
    , "persona_id"    .= fmap personaIdTexto (mPersonaId m)
    , "modulo"        .= fmap moduloTexto (mModulo m)
    , "ts_utc"        .= fmap isoUtc (mHora m)
    , "ts_precision"  .= precisionMencion
    , "ts_margen_min" .= mMargenMin m
    ]
  where
    precisionMencion
      | mHora m == Nothing = "desconocida" :: Text
      | mMargenMin m > 0   = "aproximada"
      | otherwise          = "exacta"

-- ---------------------------------------------------------------------
-- Identidad y hora
-- ---------------------------------------------------------------------

personaTexto :: Evento -> Maybe Text
personaTexto e =
  evPersonaTexto e <|>
    case evPersona e of
      Just (Desconocida t) -> Just t
      _                    -> Nothing

personaIdJson :: Maybe Persona -> Maybe Text
personaIdJson (Just (Conocida pid)) = Just (personaIdTexto pid)
personaIdJson _                     = Nothing

tarjetaDeEvento :: Evento -> Maybe Text
tarjetaDeEvento e =
  case evTipo e of
    AccesoTarjeta tarjeta _ _ _ _
      | evEstado e /= EstadoCorrupto -> Just (tarjetaTexto tarjeta)
    _ -> Nothing

moduloDeEvento :: TipoEvento -> Maybe Text
moduloDeEvento (AccesoTarjeta _ _ desde hacia resultado) =
  Just (moduloTexto (case resultado of
    Concedido -> hacia
    Denegado  -> desde))
moduloDeEvento (ConteoPersonas modulo _)      = Just (moduloTexto modulo)
moduloDeEvento (LecturaTemperatura sensor _)  = Just (moduloTexto (moduloDeSensor sensor))
moduloDeEvento (MensajeRadio _ _ modulo _)     = fmap moduloTexto modulo
moduloDeEvento _                              = Nothing

puertaDeEvento :: TipoEvento -> Maybe Text
puertaDeEvento (AccesoTarjeta _ puerta _ _ _) = Just (puertaTexto puerta)
puertaDeEvento _                              = Nothing

horaJson :: HoraEvidencia -> Maybe Text
horaJson (Exacta t)        = Just (isoUtc t)
horaJson (Aproximada t _)  = Just (isoUtc t)
horaJson HoraDesconocida   = Nothing

precisionTexto :: HoraEvidencia -> Text
precisionTexto (Exacta _)       = "exacta"
precisionTexto (Aproximada _ _) = "aproximada"
precisionTexto HoraDesconocida  = "desconocida"

margenMin :: HoraEvidencia -> Int
margenMin (Aproximada _ n) = n
margenMin _                = 0

isoUtc :: UTCTime -> Text
isoUtc = T.pack . formatTime defaultTimeLocale "%Y-%m-%dT%H:%M:%SZ"
