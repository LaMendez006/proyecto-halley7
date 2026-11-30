{-# LANGUAGE OverloadedStrings #-}

-- | Parser de energia.json.
--
-- Un registro puede ser una lectura de consumo, un corte o un
-- restablecimiento. Las lecturas y los cortes parcialmente inválidos se
-- conservan como evidencia sospechosa; un registro ilegible se conserva
-- como evento corrupto.
module Parser.Energia
  ( parseEnergia
  ) where

import Data.Aeson (Value (..), eitherDecodeStrict')
import qualified Data.Aeson as A
import qualified Data.Aeson.Key as Key
import qualified Data.Aeson.KeyMap as KM
import qualified Data.ByteString.Lazy.Char8 as BL
import Data.Foldable (toList)
import Data.List (foldl', nub, sort, sortOn)
import Data.Text (Text)
import qualified Data.Text as T
import Data.Text.Encoding (encodeUtf8)
import Data.Time (UTCTime)
import Tipos
import Hora
import CSV

parseEnergia :: Text -> ([Problema], [Evento])
parseEnergia txt =
  case eitherDecodeStrict' (encodeUtf8 txt) of
    Left errorJson ->
      ([ problema Energia 1 Corrupto
           ("JSON inválido: " <> T.pack errorJson) txt Alta
       ], [])
    Right (Object raiz) ->
      case KM.lookup "registros" raiz of
        Just (Array registros) ->
          let (problemas, eventos) =
                foldl' paso ([], []) (zip [1 ..] (toList registros))
          in (reverse problemas, reverse eventos)
        _ ->
          ([ problema Energia 1 Corrupto
               "falta el arreglo 'registros'" txt Alta
           ], [])
    Right _ ->
      ([ problema Energia 1 Corrupto
           "la raíz del JSON no es un objeto" txt Alta
       ], [])

paso :: ([Problema], [Evento]) -> (Int, Value) -> ([Problema], [Evento])
paso (problemas, eventos) (n, valor) =
  case valor of
    Object obj ->
      let (ps, es) = parseRegistro n valor obj
      in (reverse ps ++ problemas, reverse es ++ eventos)
    _ ->
      let (ps, es) = corrupto n valor "el registro no es un objeto"
      in (reverse ps ++ problemas, reverse es ++ eventos)

parseRegistro :: Int -> Value -> KM.KeyMap Value -> ([Problema], [Evento])
parseRegistro n valor obj =
  case (lookupText "ts" obj, lookupText "tipo" obj) of
    (Just tsTxt, Just tipoTxt) ->
      case parseHoraEnergia tsTxt of
        Left errorHora ->
          corrupto n valor ("hora inválida: " <> errorHora)
        Right hora ->
          case T.toLower (T.strip tipoTxt) of
            "lectura" ->
              parseLectura n valor tsTxt hora obj
            "corte" ->
              parseCorte n valor tsTxt hora obj
            "restablecido" ->
              ([], [evento n valor tsTxt (Exacta hora)
                        EnergiaRestablecida EstadoValido])
            otro ->
              corrupto n valor ("tipo de registro desconocido: " <> otro)
    _ ->
      corrupto n valor "faltan 'ts' o 'tipo'"

parseLectura
  :: Int
  -> Value
  -> Text
  -> UTCTime
  -> KM.KeyMap Value
  -> ([Problema], [Evento])
parseLectura n valor tsTxt hora obj =
  case KM.lookup "consumo_kw" obj of
    Just (Object consumo) ->
      let (errores, pares) = paresConsumo consumo
          eid = idEvento n
          estado = if null errores then EstadoValido else EstadoSospechoso
          eventoConsumo = evento n valor tsTxt (Exacta hora)
            (ConsumoElectrico (sortOn fst pares)) estado
          problemas = problemaSi n valor errores eid
      in (problemas, [eventoConsumo])
    _ ->
      corrupto n valor "una lectura no trae 'consumo_kw'"

parseCorte
  :: Int
  -> Value
  -> Text
  -> UTCTime
  -> KM.KeyMap Value
  -> ([Problema], [Evento])
parseCorte n valor tsTxt hora obj =
  case KM.lookup "afecta" obj of
    Just (Array afectados) ->
      let (errores, modulos) = modulosAfectados (toList afectados)
          nota = lookupText "nota" obj
          eid = idEvento n
          estado = if null errores then EstadoValido else EstadoSospechoso
          eventoCorte = evento n valor tsTxt (Exacta hora)
            (CorteEnergia (sort (nub modulos)) nota) estado
          problemas = problemaSi n valor errores eid
      in (problemas, [eventoCorte])
    _ ->
      corrupto n valor "un corte no trae el arreglo 'afecta'"

paresConsumo :: KM.KeyMap Value -> ([Text], [(Modulo, Double)])
paresConsumo = foldl' pasoPar ([], []) . KM.toList
  where
    pasoPar (errores, pares) (clave, valor) =
      case moduloDesdeTexto (Key.toText clave) of
        Just modulo ->
          case valor of
            Number numero ->
              (errores, (modulo, realToFrac numero) : pares)
            _ ->
              ("consumo no numérico en " <> Key.toText clave : errores, pares)
        Nothing ->
          ("módulo desconocido en consumo: " <> Key.toText clave : errores, pares)

modulosAfectados :: [Value] -> ([Text], [Modulo])
modulosAfectados = foldl' pasoModulo ([], [])
  where
    pasoModulo (errores, modulos) valor =
      case valor of
        String texto ->
          case moduloDesdeTexto texto of
            Just modulo -> (errores, modulo : modulos)
            Nothing ->
              ("módulo afectado desconocido: " <> texto : errores, modulos)
        _ ->
          ("'afecta' debe contener nombres de módulo" : errores, modulos)

problemaSi :: Int -> Value -> [Text] -> Text -> [Problema]
problemaSi n valor errores eid =
  [ conEvidencia [eid] $
      problema Energia n Corrupto
        (T.intercalate "; " errores) (textoJson valor) Alta
  | not (null errores)
  ]

corrupto :: Int -> Value -> Text -> ([Problema], [Evento])
corrupto n valor motivo =
  let eid = idEvento n
      crudo = textoJson valor
      eventoCorrupto = evento n valor "" HoraDesconocida
        (EnergiaIlegible crudo) EstadoCorrupto
      p = conEvidencia [eid] $
            problema Energia n Corrupto motivo crudo Alta
  in ([p], [eventoCorrupto])

evento
  :: Int
  -> Value
  -> Text
  -> HoraEvidencia
  -> TipoEvento
  -> EstadoEvento
  -> Evento
evento n valor horaOriginal hora tipo estado =
  Evento
    { evId = idEvento n
    , evFuente = Energia
    , evOrigen = Archivo
    , evLinea = n
    , evHora = hora
    , evHoraOriginal = horaOriginal
    , evPersonaTexto = Nothing
    , evPersona = Nothing
    , evTipo = tipo
    , evEstado = estado
    , evCrudo = textoJson valor
    }

lookupText :: Text -> KM.KeyMap Value -> Maybe Text
lookupText campo obj =
  case KM.lookup (Key.fromText campo) obj of
    Just (String texto) -> Just texto
    _                   -> Nothing

parseHoraEnergia :: Text -> Either Text UTCTime
parseHoraEnergia =
  parseIsoSinZona . T.dropWhileEnd (== 'Z') . T.strip

textoJson :: Value -> Text
textoJson = T.pack . BL.unpack . A.encode

idEvento :: Int -> Text
idEvento n = "ene-" <> pad6 n

conEvidencia :: [Text] -> Problema -> Problema
conEvidencia ids p = p { pEvidencia = ids }
