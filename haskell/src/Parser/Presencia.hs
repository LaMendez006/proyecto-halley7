{-# LANGUAGE OverloadedStrings #-}

-- | Parser de presencia.csv.
--
-- La fuente usa ';' como separador y horas "HH.MM" sin fecha. Normaliza
-- LAB_B a LAB-B, conserva la fila SIN_ENERGIA y separa la línea fusionada
-- documentando la interpretación elegida.
module Parser.Presencia
  ( parsePresencia
  ) where

import Data.Char (isDigit)
import Data.List (foldl')
import Data.Text (Text)
import qualified Data.Text as T
import Text.Read (readMaybe)
import Tipos
import Hora
import CSV

-- | Parsea el archivo completo. No identifica personas: la presencia
-- solo cuenta cuántas hay en cada módulo.
parsePresencia :: Text -> ([Problema], [Evento])
parsePresencia txt =
  let (problemasCabecera, filas) =
        prepararCon ';' Presencia ["hora", "modulo", "personas"] txt
      problemasSeparador =
        [ problema Presencia 1 SeparadorDistinto
            "la fuente separa columnas con ';' en vez de ','; se parsea con separador específico"
            (encabezado txt) Baja
        | null problemasCabecera
        ]
      (problemas, eventos) = foldl' paso ([], []) filas
  in (problemasSeparador ++ problemasCabecera ++ reverse problemas,
      reverse eventos)

paso :: ([Problema], [Evento]) -> (Int, Text) -> ([Problema], [Evento])
paso (problemas, eventos) (n, crudo) =
  case camposCon ';' crudo of
    [horaTxt, moduloTxt, personasTxt]
      | T.toUpper (T.strip moduloTxt) == "*"
          && T.toUpper (T.strip personasTxt) == "SIN_ENERGIA" ->
          case parseHHMMpunto diaDelCaso horaTxt of
            Left errorHora ->
              corrupto n crudo horaTxt HoraDesconocida
                ("hora inválida: " <> errorHora) problemas eventos
            Right hora ->
              let eid = idEvento n
                  evento = eventoBase eid n crudo horaTxt (Exacta hora)
                    PresenciaSinEnergia EstadoValido
              in (problemas, evento : eventos)
      | otherwise ->
          case (parseHHMMpunto diaDelCaso horaTxt,
                moduloDesdeTexto moduloTxt,
                enteroPersonas personasTxt) of
            (Right hora, Just modulo, Just cantidad) ->
              let eid = idEvento n
                  problemaModulo =
                    [ conEvidencia [eid] $
                        problema Presencia n ModuloNombreAlterno
                          ("nombre alterno de módulo: " <> T.strip moduloTxt
                           <> " (normalizado a " <> moduloTexto modulo <> ")")
                          crudo Baja
                    | T.toUpper (T.strip moduloTxt) /= moduloTexto modulo
                    ]
                  evento = eventoBase eid n crudo horaTxt (Exacta hora)
                    (ConteoPersonas modulo cantidad) EstadoValido
              in (reverse problemaModulo ++ problemas, evento : eventos)
            (Left errorHora, _, _) ->
              corrupto n crudo horaTxt HoraDesconocida
                ("hora inválida: " <> errorHora) problemas eventos
            (_, Nothing, _) ->
              corrupto n crudo horaTxt (horaDe horaTxt)
                ("módulo desconocido: " <> T.strip moduloTxt) problemas eventos
            (_, _, Nothing) ->
              corrupto n crudo horaTxt (horaDe horaTxt)
                ("cantidad de personas inválida: " <> T.strip personasTxt)
                problemas eventos
    [modulo1Txt, fusionTxt, modulo2Txt, personas2Txt] ->
      casoFusion n crudo modulo1Txt fusionTxt modulo2Txt personas2Txt
        problemas eventos
    _ ->
      corrupto n crudo (T.takeWhile (/= ';') crudo) HoraDesconocida
        "se esperaban 3 columnas: hora;modulo;personas" problemas eventos

-- | Línea fusionada del catálogo: DOR;201.30;LAB-A;0 significa
-- 01.30;DOR;2 y 01.30;LAB-A;0. Se conservan ambos eventos y se
-- registra la interpretación elegida.
casoFusion
  :: Int
  -> Text
  -> Text
  -> Text
  -> Text
  -> Text
  -> [Problema]
  -> [Evento]
  -> ([Problema], [Evento])
casoFusion n crudo modulo1Txt fusionTxt modulo2Txt personas2Txt problemas eventos =
  case (moduloDesdeTexto modulo1Txt,
        separarFusion fusionTxt,
        moduloDesdeTexto modulo2Txt,
        enteroPersonas personas2Txt) of
    (Just modulo1, Just (cantidad1, horaTxt), Just modulo2, Just cantidad2) ->
      case parseHHMMpunto diaDelCaso horaTxt of
        Left errorHora ->
          corrupto n crudo horaTxt HoraDesconocida
            ("línea fusionada con hora inválida: " <> errorHora)
            problemas eventos
        Right hora ->
          let eid1 = idEvento n
              eid2 = idEvento n <> "-b"
              evento1 = eventoBase eid1 n crudo horaTxt (Exacta hora)
                (ConteoPersonas modulo1 cantidad1) EstadoSospechoso
              evento2 = eventoBase eid2 n crudo horaTxt (Exacta hora)
                (ConteoPersonas modulo2 cantidad2) EstadoSospechoso
              p = conEvidencia [eid1, eid2] $
                    problema Presencia n LineaFusionada
                      ("se interpretó como dos filas: "
                       <> horaTxt <> ";" <> moduloTexto modulo1 <> ";"
                       <> T.pack (show cantidad1) <> " y "
                       <> horaTxt <> ";" <> moduloTexto modulo2 <> ";"
                       <> T.pack (show cantidad2))
                      crudo Media
          in (p : problemas, evento2 : evento1 : eventos)
    _ ->
      corrupto n crudo (T.takeWhile (/= ';') crudo) HoraDesconocida
        "línea con 4 columnas que no se pudo separar como fusión"
        problemas eventos

eventoBase
  :: Text
  -> Int
  -> Text
  -> Text
  -> HoraEvidencia
  -> TipoEvento
  -> EstadoEvento
  -> Evento
eventoBase eid n crudo horaOriginal hora tipo estado =
  Evento
    { evId = eid
    , evFuente = Presencia
    , evOrigen = Archivo
    , evLinea = n
    , evHora = hora
    , evHoraOriginal = horaOriginal
    , evPersonaTexto = Nothing
    , evPersona = Nothing
    , evTipo = tipo
    , evEstado = estado
    , evCrudo = crudo
    }

corrupto
  :: Int
  -> Text
  -> Text
  -> HoraEvidencia
  -> Text
  -> [Problema]
  -> [Evento]
  -> ([Problema], [Evento])
corrupto n crudo horaOriginal hora motivo problemas eventos =
  let eid = idEvento n
      evento = eventoBase eid n crudo horaOriginal hora
        (PresenciaIlegible crudo) EstadoCorrupto
      p = conEvidencia [eid] $
            problema Presencia n Corrupto motivo crudo Alta
  in (p : problemas, evento : eventos)

-- | "201.30" -> (2, "01.30"): la cantidad quedó pegada a la hora.
separarFusion :: Text -> Maybe (Int, Text)
separarFusion t
  | T.length t <= 5 = Nothing
  | otherwise =
      let (prefijo, horaTxt) = T.splitAt (T.length t - 5) t
      in if T.all isDigit prefijo
           then do
             cantidad <- readMaybe (T.unpack prefijo)
             pure (cantidad, horaTxt)
           else Nothing

enteroPersonas :: Text -> Maybe Int
enteroPersonas t =
  case readMaybe (T.unpack (T.strip t)) of
    Just n | n >= 0 -> Just n
    _               -> Nothing

horaDe :: Text -> HoraEvidencia
horaDe t =
  case parseHHMMpunto diaDelCaso t of
    Right hora -> Exacta hora
    Left _     -> HoraDesconocida

idEvento :: Int -> Text
idEvento n = "pres-" <> pad6 n

conEvidencia :: [Text] -> Problema -> Problema
conEvidencia ids p = p { pEvidencia = ids }

encabezado :: Text -> Text
encabezado =
  T.strip . T.takeWhile (/= '\n') . T.dropWhile (== '\xfeff')
