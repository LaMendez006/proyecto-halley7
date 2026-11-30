{-# LANGUAGE OverloadedStrings #-}

-- | Parser de tarjetas.csv.
--
-- Conserva una fila duplicada como problema, guarda la fila corrupta como
-- evento con estado corrupto y marca como sospechoso el uso de una tarjeta
-- reportada como perdida. No descarta ninguna línea en silencio.
module Parser.Tarjetas
  ( parseTarjetas
  ) where

import Data.List (foldl')
import qualified Data.Map.Strict as M
import Data.Maybe (isNothing)
import Data.Text (Text)
import qualified Data.Text as T
import Data.Time (UTCTime, utctDay)
import Tipos
import Persona
import Hora
import CSV

-- | Parsea el archivo completo. La tabla de identidad se usa para asociar
-- la tarjeta con su dueño y para saber si estaba reportada como perdida.
parseTarjetas :: TablaIdentidad -> Text -> ([Problema], [Evento])
parseTarjetas tabla txt =
  let (problemasCabecera, filas) =
        preparar Tarjetas
          ["fecha_hora", "tarjeta", "puerta", "desde", "hacia", "resultado"]
          txt
      (problemas, eventos, _) =
        foldl' (pasoTarjeta tabla) ([], [], M.empty) filas
  in (problemasCabecera ++ reverse problemas, reverse eventos)

type Vistos = M.Map (Tarjeta, Puerta, UTCTime) Text

pasoTarjeta
  :: TablaIdentidad
  -> ([Problema], [Evento], Vistos)
  -> (Int, Text)
  -> ([Problema], [Evento], Vistos)
pasoTarjeta tabla (problemas, eventos, vistos) (n, crudo) =
  case campos crudo of
    [fechaTxt, tarjetaTxt, puertaTxt, desdeTxt, haciaTxt, resultadoTxt] ->
      case parseIsoSinZona fechaTxt of
        Left errorHora ->
          corrupto n crudo fechaTxt HoraDesconocida
            ("hora inválida: " <> errorHora)
            problemas eventos vistos
        Right hora ->
          case (puertaDesdeTexto puertaTxt,
                moduloDesdeTexto desdeTxt,
                moduloDesdeTexto haciaTxt,
                resultadoDesdeTexto resultadoTxt) of
            (Just puerta, Just desde, Just hacia, Just resultado)
              | T.null (T.strip tarjetaTxt) ->
                  corrupto n crudo fechaTxt (Exacta hora)
                    "tarjeta vacía"
                    problemas eventos vistos
              | otherwise ->
                  valido tabla n crudo fechaTxt hora
                    (Tarjeta (T.strip tarjetaTxt)) puerta desde hacia resultado
                    problemas eventos vistos
            _ ->
              corrupto n crudo fechaTxt (Exacta hora)
                "puerta, módulos o resultado inválidos"
                problemas eventos vistos
    _ ->
      corrupto n crudo (T.takeWhile (/= ',') crudo) HoraDesconocida
        "se esperaban 6 columnas: fecha_hora,tarjeta,puerta,desde,hacia,resultado"
        problemas eventos vistos

valido
  :: TablaIdentidad
  -> Int
  -> Text
  -> Text
  -> UTCTime
  -> Tarjeta
  -> Puerta
  -> Modulo
  -> Modulo
  -> ResultadoAcceso
  -> [Problema]
  -> [Evento]
  -> Vistos
  -> ([Problema], [Evento], Vistos)
valido tabla n crudo fechaTxt hora tarjeta puerta desde hacia resultado problemas eventos vistos =
  case M.lookup clave vistos of
    Just primerId ->
      let p = conEvidencia [primerId] $
            problema Tarjetas n Duplicado
              ("línea repetida de " <> primerId) crudo Media
      in (p : problemas, eventos, vistos)
    Nothing ->
      let eid = idEvento n
          pid = personaDeTarjeta tabla tarjeta
          perdida = esTarjetaPerdidaEn (utctDay hora) tarjeta tabla
          estado
            | perdida || isNothing pid = EstadoSospechoso
            | otherwise = EstadoValido
          persona = maybe (Desconocida (tarjetaTexto tarjeta)) Conocida pid
          evento = Evento
            { evId = eid
            , evFuente = Tarjetas
            , evOrigen = Archivo
            , evLinea = n
            , evHora = Exacta hora
            , evHoraOriginal = fechaTxt
            , evPersonaTexto = Nothing
            , evPersona = Just persona
            , evTipo = AccesoTarjeta tarjeta puerta desde hacia resultado
            , evEstado = estado
            , evCrudo = crudo
            }
          problemasNuevos =
            [ conEvidencia [eid] $
                problema Tarjetas n TarjetaSospechosa
                  ("tarjeta reportada como perdida desde antes del "
                   <> T.pack (show (utctDay hora)))
                  crudo Alta
            | perdida
            ] ++
            [ conEvidencia [eid] $
                problema Tarjetas n TarjetaSospechosa
                  ("tarjeta no catalogada: " <> tarjetaTexto tarjeta)
                  crudo Media
            | isNothing pid
            ]
      in (reverse problemasNuevos ++ problemas,
          evento : eventos,
          M.insert clave eid vistos)
  where
    clave = (tarjeta, puerta, hora)

corrupto
  :: Int
  -> Text
  -> Text
  -> HoraEvidencia
  -> Text
  -> [Problema]
  -> [Evento]
  -> Vistos
  -> ([Problema], [Evento], Vistos)
corrupto n crudo horaOriginal hora motivo problemas eventos vistos =
  let eid = idEvento n
      evento = Evento
        { evId = eid
        , evFuente = Tarjetas
        , evOrigen = Archivo
        , evLinea = n
        , evHora = hora
        , evHoraOriginal = horaOriginal
        , evPersonaTexto = Nothing
        , evPersona = Nothing
        , evTipo = AccesoIlegible crudo
        , evEstado = EstadoCorrupto
        , evCrudo = crudo
        }
      p = conEvidencia [eid] $
            problema Tarjetas n Corrupto motivo crudo Alta
  in (p : problemas, evento : eventos, vistos)

idEvento :: Int -> Text
idEvento n = "tarj-" <> pad6 n

conEvidencia :: [Text] -> Problema -> Problema
conEvidencia ids p = p { pEvidencia = ids }
