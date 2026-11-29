{-# LANGUAGE OverloadedStrings #-}

-- | Identidad única de las personas: tarjetas, alias y accesos.
--
-- Las decisiones de identidad son datos puros: no se leen archivos aquí.
-- 'Referencia' construye la tabla a partir de personal.csv; este módulo
-- solo resuelve nombres y tarjetas contra esa tabla.
module Persona
  ( PersonaInfo (..)
  , TablaIdentidad (..)
  , tablaIdentidad
  , tablaAliasBase
  , personasBase
  , resolver
  , resolverDetallado
  , candidatos
  , personaIdDe
  , personaDeTarjeta
  , tarjetaPerdida
  , esTarjetaPerdidaEn
  , tieneAcceso
  , normalizarNombre
  ) where

import Control.Applicative ((<|>))
import Data.Char (isPunctuation, isSpace)
import Data.List (nub)
import qualified Data.Map.Strict as M
import Data.Maybe (fromMaybe)
import Data.Text (Text)
import qualified Data.Text as T
import Data.Time (Day, fromGregorian)
import Tipos

-- | Los datos de una persona tal como vienen de personal.csv.
data PersonaInfo = PersonaInfo
  { piId      :: PersonaId
  , piNombre  :: Text
  , piCargo   :: Text
  , piTarjeta :: Tarjeta
  , piAccesos :: [Puerta]
  } deriving (Eq, Show)

-- | Todo lo necesario para resolver identidad y permisos.
data TablaIdentidad = TablaIdentidad
  { tiPersonas :: M.Map PersonaId PersonaInfo
  , tiAlias    :: M.Map Text [PersonaId]
  , tiTarjetas :: M.Map Tarjeta PersonaId
  , tiPerdidas :: M.Map Tarjeta Day
  } deriving (Eq, Show)

-- | Construye la tabla a partir de las personas de personal.csv.
-- Agrega como alias el nombre completo y cada una de sus palabras.
tablaIdentidad :: [PersonaInfo] -> TablaIdentidad
tablaIdentidad personas =
  let porId = M.fromList [(piId p, p) | p <- personas]
      -- No se filtran los alias aunque falte una persona: si "doc" es
      -- ambiguo, sigue siendo ambiguo. Colapsarlo a una sola persona
      -- sería elegir al azar.
      aliasBase = tablaAliasBase
      aliasNombres =
        M.fromListWith (flip (++))
          [ (normalizarNombre nombre, [piId p])
          | p <- personas
          , nombre <- piNombre p : T.words (piNombre p)
          ]
      alias = M.filter (not . null) (M.unionWith unir aliasBase aliasNombres)
      tarjetas = M.fromList [(piTarjeta p, piId p) | p <- personas]
  in TablaIdentidad
       { tiPersonas = porId
       , tiAlias = alias
       , tiTarjetas = tarjetas
       , tiPerdidas = perdidasBase
       }

-- | Alias decididos en la Fase 1. "doc" y "la doctora" son ambiguos
-- a propósito: no se elige una persona al azar.
tablaAliasBase :: M.Map Text [PersonaId]
tablaAliasBase =
  M.fromList
    [ ("jefe",        [PersonaId "okafor"])
    , ("luka",        [PersonaId "petrov"])
    , ("irene",       [PersonaId "valcarcel"])
    , ("marta ruiz",  [PersonaId "ruiz"])
    , ("doc",         [PersonaId "vidal", PersonaId "valcarcel"])
    , ("el doc",      [PersonaId "vidal", PersonaId "valcarcel"])
    , ("doctor",      [PersonaId "vidal", PersonaId "valcarcel"])
    , ("el doctor",   [PersonaId "vidal", PersonaId "valcarcel"])
    , ("doctora",     [PersonaId "vidal", PersonaId "valcarcel"])
    , ("la doctora",  [PersonaId "vidal", PersonaId "valcarcel"])
    ]

-- | Las seis personas del caso. Sirve de respaldo y para las pruebas;
-- la fuente real es personal.csv.
personasBase :: [PersonaInfo]
personasBase =
  [ PersonaInfo (PersonaId "okafor") "Tomás Okafor" "Jefe de estación"
      (Tarjeta "JS-01") [Puerta 2, Puerta 3, Puerta 4, Puerta 5, Puerta 7, Puerta 8]
  , PersonaInfo (PersonaId "vidal") "Daniel Vidal" "Médico"
      (Tarjeta "DV-02") [Puerta 2, Puerta 3]
  , PersonaInfo (PersonaId "ruiz") "Marta Ruiz" "Ingeniera eléctrica"
      (Tarjeta "MR-03") [Puerta 2, Puerta 4, Puerta 5, Puerta 7]
  , PersonaInfo (PersonaId "petrov") "Lucas Petrov" "Radiooperador"
      (Tarjeta "LP-04") [Puerta 2, Puerta 5, Puerta 7]
  , PersonaInfo (PersonaId "kimura") "Aiko Kimura" "Bióloga"
      (Tarjeta "AK-05") [Puerta 2, Puerta 3]
  , PersonaInfo (PersonaId "valcarcel") "Irene Valcárcel" "Glacióloga"
      (Tarjeta "IV-07") [Puerta 2, Puerta 3, Puerta 4]
  ]

-- | Resuelve un nombre o alias. Nunca inventa una identidad.
resolver :: TablaIdentidad -> Text -> Persona
resolver tabla = fst . resolverDetallado tabla

-- | Resuelve y dice qué problema de alias corresponde registrar.
resolverDetallado :: TablaIdentidad -> Text -> (Persona, Maybe TipoProblema)
resolverDetallado tabla crudo =
  case candidatosDe tabla crudo of
    [] ->
      (Desconocida crudo, Nothing)
    [pid] ->
      let problema
            | esNombreCanonico tabla pid (normalizarNombre crudo) = Nothing
            | otherwise = Just AliasUsado
      in (Conocida pid, problema)
    pids ->
      (Ambigua (nub pids), Just AliasAmbiguo)

candidatosDe :: TablaIdentidad -> Text -> [PersonaId]
candidatosDe tabla crudo =
  let n = normalizarNombre crudo
      directo = M.lookup n (tiAlias tabla)
      sinArticulo = M.lookup (quitarArticulo n) (tiAlias tabla)
  in fromMaybe [] (directo <|> sinArticulo)

esNombreCanonico :: TablaIdentidad -> PersonaId -> Text -> Bool
esNombreCanonico tabla pid n =
  case M.lookup pid (tiPersonas tabla) of
    Just p  -> normalizarNombre (piNombre p) == n
    Nothing -> False

quitarArticulo :: Text -> Text
quitarArticulo n =
  fromMaybe n $
    foldr
      (\articulo acc -> T.stripPrefix articulo n <|> acc)
      Nothing
      ["el ", "la ", "los ", "las ", "un ", "una "]

-- | Personas candidatas de una resolución (vacío si es desconocida).
candidatos :: Persona -> [PersonaId]
candidatos (Conocida pid) = [pid]
candidatos (Ambigua pids) = pids
candidatos (Desconocida _) = []

personaIdDe :: Persona -> Maybe PersonaId
personaIdDe (Conocida pid) = Just pid
personaIdDe _ = Nothing

personaDeTarjeta :: TablaIdentidad -> Tarjeta -> Maybe PersonaId
personaDeTarjeta tabla tarjeta = M.lookup tarjeta (tiTarjetas tabla)

tarjetaPerdida :: TablaIdentidad -> Tarjeta -> Maybe Day
tarjetaPerdida tabla tarjeta = M.lookup tarjeta (tiPerdidas tabla)

-- | ¿La tarjeta ya estaba reportada como perdida en esa fecha?
esTarjetaPerdidaEn :: Day -> Tarjeta -> TablaIdentidad -> Bool
esTarjetaPerdidaEn dia tarjeta tabla =
  maybe False (<= dia) (tarjetaPerdida tabla tarjeta)

tieneAcceso :: TablaIdentidad -> PersonaId -> Puerta -> Bool
tieneAcceso tabla pid puerta =
  case M.lookup pid (tiPersonas tabla) of
    Just p  -> puerta `elem` piAccesos p
    Nothing -> False

-- | Normaliza un nombre para compararlo: minúsculas, sin acentos,
-- sin puntuación en los extremos y con espacios simples.
normalizarNombre :: Text -> Text
normalizarNombre =
  T.unwords
    . T.words
    . T.map quitarAcento
    . T.toLower
    . T.dropAround (\c -> isSpace c || isPunctuation c)
    . T.strip

quitarAcento :: Char -> Char
quitarAcento c =
  case c of
    'á' -> 'a'; 'à' -> 'a'; 'ä' -> 'a'; 'â' -> 'a'; 'ã' -> 'a'
    'é' -> 'e'; 'è' -> 'e'; 'ë' -> 'e'; 'ê' -> 'e'
    'í' -> 'i'; 'ì' -> 'i'; 'ï' -> 'i'; 'î' -> 'i'
    'ó' -> 'o'; 'ò' -> 'o'; 'ö' -> 'o'; 'ô' -> 'o'; 'õ' -> 'o'
    'ú' -> 'u'; 'ù' -> 'u'; 'ü' -> 'u'; 'û' -> 'u'
    'ñ' -> 'n'; 'ç' -> 'c'
    _   -> c

-- | La tarjeta LP-04 de Petrov fue reportada como perdida el 12/06/2041.
perdidasBase :: M.Map Tarjeta Day
perdidasBase = M.fromList [(Tarjeta "LP-04", fromGregorian 2041 6 12)]

unir :: [PersonaId] -> [PersonaId] -> [PersonaId]
unir xs ys = nub (xs ++ ys)
