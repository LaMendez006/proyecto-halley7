{-# LANGUAGE OverloadedStrings #-}

-- Moldeado del problema
module Tipos
  ( Fuente (..), Modulo (..), Puerta (..), Tarjeta (..), Sensor (..)
  , ResultadoAcceso (..), PersonaId (..), Persona (..), HoraEvidencia (..)
  , Origen (..), Mencion (..), DatoPerdida (..)
  , TipoEvento (..), EstadoEvento (..), Evento (..)
  , Severidad (..), TipoProblema (..), Problema (..)
  , fuenteTexto, fuenteDesdeTexto
  , moduloTexto, moduloDesdeTexto, moduloDeSensor
  , puertaTexto, puertaDesdeTexto
  , tarjetaTexto, sensorTexto, sensorDesdeTexto
  , personaIdTexto, resultadoTexto, resultadoDesdeTexto
  , origenTexto, estadoTexto, severidadTexto, tipoProblemaTexto
  ) where

import Data.Text (Text)
import qualified Data.Text as T
import Data.Time (UTCTime)
import Text.Read (readMaybe)

-- | Las seis fuentes de evidencia y las dos de referencia.
data Fuente
  = Tarjetas | Radio | Energia | Presencia | Temperatura | Bitacora
  | Personal | Estacion
  deriving (Eq, Ord, Show, Enum, Bounded)

-- | Los módulos de la estación.
data Modulo = COM | DOR | LabA | LabB | GEN | RAD | ALM | EXT
  deriving (Eq, Ord, Show, Enum, Bounded)

newtype Puerta  = Puerta Int      deriving (Eq, Ord, Show)
newtype Tarjeta = Tarjeta Text    deriving (Eq, Ord, Show)
data Sensor = TAlm | TExt         deriving (Eq, Ord, Show)

data ResultadoAcceso = Concedido | Denegado deriving (Eq, Ord, Show)

newtype PersonaId = PersonaId Text deriving (Eq, Ord, Show)

-- | Quién es la persona de un registro: conocida, ambigua o sin identificar.
data Persona
  = Conocida PersonaId
  | Ambigua [PersonaId]
  | Desconocida Text
  deriving (Eq, Show)

-- | Cuándo ocurrió algo, con honestidad sobre la precisión.
data HoraEvidencia
  = Exacta UTCTime
  | Aproximada UTCTime Int
  | HoraDesconocida
  deriving (Eq, Show)

-- | De dónde salió un registro. Coincide con evidencia.origen en PostgreSQL.
data Origen = Archivo | Vivo | Derivada
  deriving (Eq, Ord, Show, Enum, Bounded)

-- | Una persona mencionada dentro de un mensaje o una nota.
-- Prolog la convierte en un evento derivado con el mismo id del padre.
data Mencion = Mencion
  { mPersonaTexto :: Maybe Text
  , mPersonaId    :: Maybe PersonaId
  , mModulo       :: Maybe Modulo
  , mHora         :: Maybe UTCTime
  , mMargenMin    :: Int
  } deriving (Eq, Show)

-- | Dato de pérdida de una tarjeta reportado en la bitácora.
data DatoPerdida = DatoPerdida
  { dpTarjeta :: Tarjeta
  , dpDesde   :: UTCTime
  } deriving (Eq, Show)

-- | Qué pasó. Cada constructor trae solo los datos que le corresponden.
data TipoEvento
  = AccesoTarjeta Tarjeta Puerta Modulo Modulo ResultadoAcceso
  | AccesoIlegible Text
  | ConteoPersonas Modulo Int
  | PresenciaIlegible Text
  | PresenciaSinEnergia
  | LecturaTemperatura Sensor Double
  | TemperaturaIlegible Text
  | EnergiaIlegible Text
  | CorteEnergia [Modulo] (Maybe Text)
  | EnergiaRestablecida
  | ConsumoElectrico [(Modulo, Double)]
  | MensajeRadio Text Text (Maybe Modulo) [Mencion]
  | NotaBitacora Text (Maybe DatoPerdida) [Mencion]
  deriving (Eq, Show)

data EstadoEvento
  = EstadoValido
  | EstadoSospechoso
  | EstadoAmbiguo
  | EstadoDuplicado
  | EstadoCorrupto
  deriving (Eq, Ord, Show, Enum, Bounded)

-- | Un registro de evidencia ya validado, con hora UTC e identidad unificadas.
data Evento = Evento
  { evId           :: Text
  , evFuente       :: Fuente
  , evOrigen       :: Origen
  , evLinea        :: Int
  , evHora         :: HoraEvidencia
  , evHoraOriginal :: Text
  , evPersonaTexto :: Maybe Text
  , evPersona      :: Maybe Persona
  , evTipo         :: TipoEvento
  , evEstado       :: EstadoEvento
  , evCrudo        :: Text
  } deriving (Eq, Show)

data Severidad = Baja | Media | Alta
  deriving (Eq, Ord, Show, Enum, Bounded)

data TipoProblema
  = Duplicado | Corrupto | SeparadorDistinto | HoraFormatoRaro | FechaAusente
  | LineaFusionada | ModuloNombreAlterno | AliasUsado | AliasAmbiguo
  | Contradiccion | TarjetaSospechosa
  deriving (Eq, Ord, Show, Enum, Bounded)

-- | Un dato que no se pudo usar tal cual. Se conserva con su motivo.
data Problema = Problema
  { pId          :: Text
  , pFuente      :: Fuente
  , pLinea       :: Int
  , pTipo        :: TipoProblema
  , pDescripcion :: Text
  , pCrudo       :: Text
  , pSeveridad   :: Severidad
  , pEvidencia   :: [Text]
  } deriving (Eq, Show)

-- ---------------------------------------------------------------------
-- Conversión entre los tipos y los textos del contrato (Java/PostgreSQL)
-- ---------------------------------------------------------------------

fuenteTexto :: Fuente -> Text
fuenteTexto Tarjetas    = "tarjetas"
fuenteTexto Radio       = "radio"
fuenteTexto Energia     = "energia"
fuenteTexto Presencia   = "presencia"
fuenteTexto Temperatura = "temperatura"
fuenteTexto Bitacora    = "bitacora"
fuenteTexto Personal    = "personal"
fuenteTexto Estacion    = "estacion"

fuenteDesdeTexto :: Text -> Maybe Fuente
fuenteDesdeTexto t =
  case T.toLower (T.strip t) of
    "tarjetas"    -> Just Tarjetas
    "radio"       -> Just Radio
    "energia"     -> Just Energia
    "presencia"   -> Just Presencia
    "temperatura" -> Just Temperatura
    "bitacora"    -> Just Bitacora
    "personal"    -> Just Personal
    "estacion"    -> Just Estacion
    _             -> Nothing

moduloTexto :: Modulo -> Text
moduloTexto COM  = "COM"
moduloTexto DOR  = "DOR"
moduloTexto LabA = "LAB-A"
moduloTexto LabB = "LAB-B"
moduloTexto GEN  = "GEN"
moduloTexto RAD  = "RAD"
moduloTexto ALM  = "ALM"
moduloTexto EXT  = "EXT"

-- | Normaliza el nombre del módulo: acepta "LAB_B" y "lab-a".
moduloDesdeTexto :: Text -> Maybe Modulo
moduloDesdeTexto t =
  case T.toUpper (T.replace "_" "-" (T.strip t)) of
    "COM"   -> Just COM
    "DOR"   -> Just DOR
    "LAB-A" -> Just LabA
    "LAB-B" -> Just LabB
    "GEN"   -> Just GEN
    "RAD"   -> Just RAD
    "ALM"   -> Just ALM
    "EXT"   -> Just EXT
    _       -> Nothing

moduloDeSensor :: Sensor -> Modulo
moduloDeSensor TAlm = ALM
moduloDeSensor TExt = EXT

puertaTexto :: Puerta -> Text
puertaTexto (Puerta n) = "P" <> T.pack (show n)

puertaDesdeTexto :: Text -> Maybe Puerta
puertaDesdeTexto t =
  case T.uncons (T.toUpper (T.strip t)) of
    Just ('P', resto) ->
      case readMaybe (T.unpack resto) of
        Just n | n >= 1 && n <= 8 -> Just (Puerta n)
        _                         -> Nothing
    _ -> Nothing

tarjetaTexto :: Tarjeta -> Text
tarjetaTexto (Tarjeta t) = t

sensorTexto :: Sensor -> Text
sensorTexto TAlm = "T-ALM"
sensorTexto TExt = "T-EXT"

sensorDesdeTexto :: Text -> Maybe Sensor
sensorDesdeTexto t =
  case T.toUpper (T.strip t) of
    "T-ALM" -> Just TAlm
    "T-EXT" -> Just TExt
    _       -> Nothing

personaIdTexto :: PersonaId -> Text
personaIdTexto (PersonaId t) = t

resultadoTexto :: ResultadoAcceso -> Text
resultadoTexto Concedido = "OK"
resultadoTexto Denegado  = "DENEGADO"

resultadoDesdeTexto :: Text -> Maybe ResultadoAcceso
resultadoDesdeTexto t =
  case T.toUpper (T.strip t) of
    "OK"       -> Just Concedido
    "DENEGADO" -> Just Denegado
    _          -> Nothing

origenTexto :: Origen -> Text
origenTexto Archivo  = "archivo"
origenTexto Vivo     = "vivo"
origenTexto Derivada = "derivada"

estadoTexto :: EstadoEvento -> Text
estadoTexto EstadoValido     = "valido"
estadoTexto EstadoSospechoso = "sospechoso"
estadoTexto EstadoAmbiguo    = "ambiguo"
estadoTexto EstadoDuplicado  = "duplicado"
estadoTexto EstadoCorrupto   = "corrupto"

severidadTexto :: Severidad -> Text
severidadTexto Baja  = "baja"
severidadTexto Media = "media"
severidadTexto Alta  = "alta"

tipoProblemaTexto :: TipoProblema -> Text
tipoProblemaTexto Duplicado            = "duplicado"
tipoProblemaTexto Corrupto             = "corrupto"
tipoProblemaTexto SeparadorDistinto    = "separador_distinto"
tipoProblemaTexto HoraFormatoRaro      = "hora_formato_raro"
tipoProblemaTexto FechaAusente         = "fecha_ausente"
tipoProblemaTexto LineaFusionada       = "linea_fusionada"
tipoProblemaTexto ModuloNombreAlterno  = "modulo_nombre_alterno"
tipoProblemaTexto AliasUsado           = "alias_usado"
tipoProblemaTexto AliasAmbiguo         = "alias_ambiguo"
tipoProblemaTexto Contradiccion        = "contradiccion"
tipoProblemaTexto TarjetaSospechosa    = "tarjeta_sospechosa"
