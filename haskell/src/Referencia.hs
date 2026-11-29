{-# LANGUAGE OverloadedStrings #-}

-- | Lectura de los dos archivos de referencia: personal.csv y estacion.csv.
--
-- Los parsers son puros y devuelven también los problemas encontrados.
-- Leer los archivos del disco es responsabilidad de Main.
module Referencia
  ( PersonaInfo (..)
  , TablaIdentidad (..)
  , Conexion (..)
  , TablaEstacion (..)
  , parsePersonal
  , parseEstacion
  , construirIdentidad
  , conexionDePuerta
  , conexiones
  , vecinosDe
  , puertaEntre
  ) where

import Data.Either (partitionEithers)
import Data.List (nub, sort)
import Data.Maybe (listToMaybe)
import qualified Data.Set as S
import Data.Text (Text)
import qualified Data.Text as T
import Tipos
import Persona

-- | Una puerta de estacion.csv y los módulos que conecta.
data Conexion = Conexion
  { cPuerta      :: Puerta
  , cModulo1     :: Modulo
  , cModulo2     :: Modulo
  , cTieneLector :: Bool
  } deriving (Eq, Show)

newtype TablaEstacion = TablaEstacion
  { teConexiones :: [Conexion]
  } deriving (Eq, Show)

construirIdentidad :: [PersonaInfo] -> TablaIdentidad
construirIdentidad = tablaIdentidad

-- ---------------------------------------------------------------------
-- personal.csv
-- ---------------------------------------------------------------------

parsePersonal :: Text -> ([Problema], [PersonaInfo])
parsePersonal txt =
  let (problemasCabecera, filas) =
        preparar Personal ["tarjeta", "nombre", "cargo", "accesos"] txt
      (problemas, personas, _) = foldl' pasoPersonal ([], [], S.empty) filas
  in (problemasCabecera ++ reverse problemas, reverse personas)

pasoPersonal
  :: ([Problema], [PersonaInfo], S.Set Tarjeta)
  -> (Int, Text)
  -> ([Problema], [PersonaInfo], S.Set Tarjeta)
pasoPersonal (problemas, personas, vistas) (n, crudo) =
  case campos crudo of
    [tarjetaTxt, nombreTxt, cargoTxt, accesosTxt] ->
      let palabras = T.words nombreTxt
          tarjeta = Tarjeta tarjetaTxt
          apellido = case reverse palabras of
            (x:_) -> x
            []    -> ""
          (accesosRaros, accesos) =
            partitionEithers
              [ maybe (Left x) Right (puertaDesdeTexto x)
              | x <- T.words accesosTxt
              ]
          problemasAcceso =
            [ problema Personal n Corrupto
                ("puerta de acceso desconocida: " <> x) crudo Baja
            | x <- accesosRaros
            ]
          pid = PersonaId (normalizarNombre apellido)
          info = PersonaInfo pid nombreTxt cargoTxt tarjeta (sort (nub accesos))
      in if T.null tarjetaTxt || null palabras
           then (problema Personal n Corrupto "fila de personal incompleta" crudo Alta : problemas,
                 personas, vistas)
           else if tarjeta `S.member` vistas
             then (problema Personal n Duplicado
                     ("tarjeta repetida: " <> tarjetaTexto tarjeta) crudo Media : problemas,
                   personas, vistas)
             else (problemasAcceso ++ problemas, info : personas, S.insert tarjeta vistas)
    _ ->
      (problema Personal n Corrupto
         "se esperaban 4 columnas: tarjeta,nombre,cargo,accesos" crudo Alta : problemas,
       personas, vistas)

-- ---------------------------------------------------------------------
-- estacion.csv
-- ---------------------------------------------------------------------

parseEstacion :: Text -> ([Problema], TablaEstacion)
parseEstacion txt =
  let (problemasCabecera, filas) =
        preparar Estacion ["puerta", "modulo_1", "modulo_2", "lector_tarjeta"] txt
      (problemas, conexionesEncontradas, _) =
        foldl' pasoEstacion ([], [], S.empty) filas
  in (problemasCabecera ++ reverse problemas,
      TablaEstacion (reverse conexionesEncontradas))

pasoEstacion
  :: ([Problema], [Conexion], S.Set Puerta)
  -> (Int, Text)
  -> ([Problema], [Conexion], S.Set Puerta)
pasoEstacion (problemas, conexionesEncontradas, vistas) (n, crudo) =
  case campos crudo of
    [puertaTxt, modulo1Txt, modulo2Txt, lectorTxt] ->
      case (puertaDesdeTexto puertaTxt,
            moduloDesdeTexto modulo1Txt,
            moduloDesdeTexto modulo2Txt,
            lectorDesdeTexto lectorTxt) of
        (Just puerta, Just m1, Just m2, Just lector)
          | m1 == m2 ->
              (problema Estacion n Corrupto
                 "una puerta no puede conectar un módulo consigo mismo" crudo Alta
                 : problemas, conexionesEncontradas, vistas)
          | puerta `S.member` vistas ->
              (problema Estacion n Duplicado
                 ("puerta repetida: " <> puertaTexto puerta) crudo Media
                 : problemas, conexionesEncontradas, vistas)
          | otherwise ->
              let alternos =
                    [ problema Estacion n ModuloNombreAlterno
                        ("nombre alterno de módulo: " <> original
                         <> " (normalizado a " <> moduloTexto normal <> ")")
                        crudo Baja
                    | (original, normal) <- [(modulo1Txt, m1), (modulo2Txt, m2)]
                    , T.toUpper original /= moduloTexto normal
                    ]
              in (alternos ++ problemas,
                  Conexion puerta m1 m2 lector : conexionesEncontradas,
                  S.insert puerta vistas)
        _ ->
          (problema Estacion n Corrupto
             "puerta, módulos o lector con formato inválido" crudo Alta : problemas,
           conexionesEncontradas, vistas)
    _ ->
      (problema Estacion n Corrupto
         "se esperaban 4 columnas: puerta,modulo_1,modulo_2,lector_tarjeta"
         crudo Alta : problemas,
       conexionesEncontradas, vistas)

lectorDesdeTexto :: Text -> Maybe Bool
lectorDesdeTexto t =
  case T.toLower (T.strip t) of
    "si"  -> Just True
    "sí"  -> Just True
    "no"  -> Just False
    _     -> Nothing

-- ---------------------------------------------------------------------
-- Consultas sobre la tabla de la estación
-- ---------------------------------------------------------------------

conexiones :: TablaEstacion -> [Conexion]
conexiones = teConexiones

conexionDePuerta :: TablaEstacion -> Puerta -> Maybe Conexion
conexionDePuerta tabla puerta =
  listToMaybe [c | c <- teConexiones tabla, cPuerta c == puerta]

vecinosDe :: TablaEstacion -> Modulo -> [Modulo]
vecinosDe tabla modulo =
  nub
    [ otro
    | Conexion _ m1 m2 _ <- teConexiones tabla
    , otro <- [m2 | m1 == modulo] ++ [m1 | m2 == modulo]
    , otro /= modulo
    ]

puertaEntre :: TablaEstacion -> Modulo -> Modulo -> Maybe Puerta
puertaEntre tabla a b =
  listToMaybe
    [ cPuerta c
    | c <- teConexiones tabla
    , (cModulo1 c == a && cModulo2 c == b)
        || (cModulo1 c == b && cModulo2 c == a)
    ]

-- ---------------------------------------------------------------------
-- Utilidades de CSV
-- ---------------------------------------------------------------------

-- | Salta el encabezado esperado. Si no coincide, lo registra como problema
-- y sigue parseando desde la primera línea (nada se descarta en silencio).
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

campos :: Text -> [Text]
campos = map T.strip . T.splitOn ","

quitarBOM :: Text -> Text
quitarBOM = T.dropWhile (== '\xfeff')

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
pad3 n =
  let s = show n
  in T.pack (replicate (max 0 (3 - length s)) '0' ++ s)
