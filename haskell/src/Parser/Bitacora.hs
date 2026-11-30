{-# LANGUAGE OverloadedStrings #-}

-- | Parser de bitacora.txt.
--
-- Cada entrada empieza con DD/MM. La hora es opcional y puede ser
-- aproximada ("01:50 aprox."). La nota se guarda como 'NotaBitacora';
-- no se le asigna una persona al evento para no afirmar que alguien
-- estuvo en un módulo solo porque su nombre aparece en el texto.
--
-- Los alias mencionados se registran como problemas, no como evidencia
-- de presencia.
module Parser.Bitacora
  ( parseBitacora
  ) where

import Data.Char (isDigit)
import Data.List (foldl')
import Data.Text (Text)
import qualified Data.Text as T
import Data.Time (Day, UTCTime (..), secondsToDiffTime, toGregorian)
import Data.Time.Calendar (fromGregorian, fromGregorianValid)
import Text.Read (readMaybe)
import Tipos
import Persona (normalizarNombre)
import Hora
import CSV

parseBitacora :: Text -> ([Problema], [Evento])
parseBitacora txt =
  let (problemasGrupos, grupos) = agrupar txt
      (problemas, eventos) = foldl' paso ([], []) grupos
      paso (ps, es) grupo =
        let (psNuevos, esNuevos) = parseEntrada grupo
        in (reverse psNuevos ++ ps, reverse esNuevos ++ es)
  in (problemasGrupos ++ reverse problemas, reverse eventos)

-- ---------------------------------------------------------------------
-- Agrupación: una entrada puede seguir en la línea siguiente
-- ---------------------------------------------------------------------

agrupar :: Text -> ([Problema], [(Int, [Text])])
agrupar txt =
  let (actual, grupos, problemas) =
        foldl' agregar (Nothing, [], []) (zip [1 ..] (T.lines txt))
      (_, gruposFinales, problemasFinales) =
        cerrar (actual, grupos, problemas)
  in (reverse problemasFinales, reverse gruposFinales)

agregar
  :: (Maybe (Int, [Text]), [(Int, [Text])], [Problema])
  -> (Int, Text)
  -> (Maybe (Int, [Text]), [(Int, [Text])], [Problema])
agregar estado@(actual, grupos, problemas) (n, linea)
  | T.null texto = estado
  | esEncabezado texto = estado
  | esInicio texto =
      let (_, grupos', problemas') = cerrar (actual, grupos, problemas)
      in (Just (n, [texto]), grupos', problemas')
  | otherwise =
      case actual of
        Just (inicio, lineas) ->
          (Just (inicio, lineas ++ [texto]), grupos, problemas)
        Nothing ->
          (Nothing, grupos,
           problema Bitacora n Corrupto
             "continuación de bitácora sin entrada anterior" texto Media
             : problemas)
  where
    texto = T.strip linea

cerrar
  :: (Maybe (Int, [Text]), [(Int, [Text])], [Problema])
  -> (Maybe (Int, [Text]), [(Int, [Text])], [Problema])
cerrar (Nothing, grupos, problemas) = (Nothing, grupos, problemas)
cerrar (Just grupo, grupos, problemas) =
  (Nothing, grupo : grupos, problemas)

-- | Formato de inicio: "12/06 - ...".
esInicio :: Text -> Bool
esInicio t =
  T.length t >= 8
    && T.index t 2 == '/'
    && T.isPrefixOf " - " (T.drop 5 t)
    && T.all isDigit (T.take 2 t)
    && T.all isDigit (T.take 2 (T.drop 3 t))

esEncabezado :: Text -> Bool
esEncabezado t =
  let u = T.toUpper t
  in "BITÁCORA" `T.isInfixOf` u || "BITACORA" `T.isInfixOf` u

-- ---------------------------------------------------------------------
-- Una entrada
-- ---------------------------------------------------------------------

parseEntrada :: (Int, [Text]) -> ([Problema], [Evento])
parseEntrada (n, []) =
  ([problema Bitacora n Corrupto "entrada vacía" "" Media], [])
parseEntrada (n, primera : resto) =
  let crudo = T.intercalate " " (map T.strip (primera : resto))
  in case T.breakOn " - " primera of
    (fechaTxt, restoConGuion)
      | T.null restoConGuion ->
          corrupto n crudo "se esperaba 'DD/MM - texto'" HoraDesconocida
      | otherwise ->
          case parseFecha fechaTxt of
            Nothing ->
              corrupto n crudo ("fecha inválida: " <> fechaTxt) HoraDesconocida
            Just dia ->
              let restoEntrada = quitarDia (T.strip (T.drop 3 restoConGuion))
                  (horaEv, horaTexto, mensajeInicial, errorHora) =
                    parseHora dia restoEntrada
                  mensaje = T.unwords
                    (filter (not . T.null)
                      (mensajeInicial : map T.strip resto))
                  menciones = mencionesDeBitacora mensaje
                  perdida = datoPerdida mensaje
                  eid = idEvento n
                  horaOriginal
                    | T.null horaTexto = fechaTxt
                    | otherwise = fechaTxt <> " " <> horaTexto
                  estado
                    | Just _ <- errorHora = EstadoCorrupto
                    | otherwise = EstadoValido
                  problemasHora =
                    [ problema Bitacora n HoraFormatoRaro mensajeError crudo Alta
                    | Just mensajeError <- [errorHora]
                    ]
                  problemasMencion =
                    [ problema Bitacora n (tipoMencion mencionesProblema)
                        (T.intercalate "; " (map snd mencionesProblema)) crudo
                        (severidadMencion mencionesProblema)
                    | null problemasHora
                    , let mencionesProblema = mencionesDe mensaje
                    , not (null mencionesProblema)
                    ]
                  problemasNuevos =
                    map (conEvidencia [eid]) problemasHora
                      ++ map (conEvidencia [eid]) problemasMencion
                  evento = Evento
                    { evId = eid
                    , evFuente = Bitacora
                    , evOrigen = Archivo
                    , evLinea = n
                    , evHora = horaEv
                    , evHoraOriginal = horaOriginal
                    , evPersonaTexto = Nothing
                    , evPersona = Nothing
                    , evTipo = NotaBitacora mensaje perdida menciones
                    , evEstado = estado
                    , evCrudo = crudo
                    }
              in (problemasNuevos, [evento])

corrupto
  :: Int
  -> Text
  -> Text
  -> HoraEvidencia
  -> ([Problema], [Evento])
corrupto n crudo motivo hora =
  let eid = idEvento n
      evento = Evento
        { evId = eid
        , evFuente = Bitacora
        , evOrigen = Archivo
        , evLinea = n
        , evHora = hora
        , evHoraOriginal = T.takeWhile (/= ' ') crudo
        , evPersonaTexto = Nothing
        , evPersona = Nothing
        , evTipo = NotaBitacora crudo Nothing []
        , evEstado = EstadoCorrupto
        , evCrudo = crudo
        }
      p = conEvidencia [eid] $
            problema Bitacora n Corrupto motivo crudo Alta
  in ([p], [evento])

parseFecha :: Text -> Maybe Day
parseFecha t =
  case T.splitOn "/" (T.strip t) of
    [diaTxt, mesTxt] -> do
      dia <- readMaybe (T.unpack diaTxt)
      mes <- readMaybe (T.unpack mesTxt)
      let (anio, _, _) = toGregorian diaDelCaso
      fromGregorianValid anio mes dia
    _ -> Nothing

-- | Quita "Día 4." o "Día 6," del comienzo.
quitarDia :: Text -> Text
quitarDia t
  | "Día " `T.isPrefixOf` t || "Dia " `T.isPrefixOf` t =
      let (_, resto) = T.break (\c -> c == '.' || c == ',') t
      in T.strip (T.drop 1 resto)
  | otherwise = t

-- | Devuelve hora, texto original de la hora, mensaje y error opcional.
parseHora :: Day -> Text -> (HoraEvidencia, Text, Text, Maybe Text)
parseHora dia t
  | pareceHora t =
      case parseHHMMdospuntos dia (T.take 5 t) of
        Left errorHora ->
          (HoraDesconocida, T.take 5 t, limpiarInicio (T.drop 5 t),
           Just ("hora inválida: " <> errorHora))
        Right hora ->
          let resto0 = T.strip (T.drop 5 t)
              (aproximada, resto1) = quitarAprox resto0
              mensaje = limpiarInicio resto1
              horaEv
                | aproximada = Aproximada hora margenAprox
                | otherwise = Exacta hora
              horaTexto
                | aproximada = T.take 5 t <> " aprox."
                | otherwise = T.take 5 t
          in (horaEv, horaTexto, mensaje, Nothing)
  | otherwise =
      -- Sin hora explícita, la nota se ubica al mediodía del día con un
      -- margen de 12 horas. Así se conserva la fecha sin inventar una hora.
      (Aproximada (mediodia dia) 720, "", t, Nothing)

pareceHora :: Text -> Bool
pareceHora t = T.length t >= 5 && T.index t 2 == ':'

quitarAprox :: Text -> (Bool, Text)
quitarAprox t
  | "aprox." `T.isPrefixOf` T.toLower t = (True, T.drop 6 t)
  | "aprox" `T.isPrefixOf` T.toLower t = (True, T.drop 5 t)
  | otherwise = (False, t)

limpiarInicio :: Text -> Text
limpiarInicio =
  T.strip . T.dropWhile (\c -> c == '.' || c == ',' || c == ' ')

-- ---------------------------------------------------------------------
-- Alias mencionados
-- ---------------------------------------------------------------------

mencionesDe :: Text -> [(TipoProblema, Text)]
mencionesDe mensaje =
  docAmbiguo ++ doctoraResuelta ++ doctoraAmbigua ++ ireneUsada ++ lukaUsado
  where
    normalizado = " " <> normalizarNombre mensaje <> " "
    tiene palabra = (" " <> palabra <> " ") `T.isInfixOf` normalizado

    docAmbiguo =
      [ (AliasAmbiguo, "mención ambigua: doc (vidal/valcarcel)")
      | tiene "doc" || tiene "el doc"
      ]

    doctoraResuelta =
      [ (AliasUsado, "mención de alias: la doctora, resuelta por Valcárcel")
      | tiene "la doctora", tiene "valcarcel"
      ]

    doctoraAmbigua =
      [ (AliasAmbiguo, "mención ambigua: la doctora (vidal/valcarcel)")
      | tiene "la doctora", not (tiene "valcarcel")
      ]

    ireneUsada =
      [ (AliasUsado, "mención de alias: Irene -> valcarcel")
      | tiene "irene"
      ]

    lukaUsado =
      [ (AliasUsado, "mención de alias: Luka -> petrov")
      | tiene "luka"
      ]

mediodia :: Day -> UTCTime
mediodia dia =
  UTCTime dia (secondsToDiffTime (fromIntegral (12 * 3600 :: Int)))

-- | La nota del 12/06 reporta la pérdida de la tarjeta de Petrov.
datoPerdida :: Text -> Maybe DatoPerdida
datoPerdida mensaje
  | tiene "petrov" n && "perdio su tarjeta" `T.isInfixOf` n =
      Just (DatoPerdida (Tarjeta "LP-04")
        (UTCTime (fromGregorian 2041 6 12) 0))
  | otherwise = Nothing
  where
    n = normalizarNombre mensaje
    tiene palabra texto = (" " <> palabra <> " ") `T.isInfixOf` (" " <> texto <> " ")

-- | Personas y lugares que la nota ubica en el tiempo del relato.
mencionesDeBitacora :: Text -> [Mencion]
mencionesDeBitacora mensaje =
  okafor ++ doc ++ kimura ++ irene
  where
    n = normalizarNombre mensaje
    tiene palabra = (" " <> palabra <> " ") `T.isInfixOf` (" " <> n <> " ")

    okafor =
      [ Mencion (Just "Okafor") (Just (PersonaId "okafor")) (Just COM) Nothing 0
      | "escribo" `T.isInfixOf` n, "comedor" `T.isInfixOf` n
      ]

    doc =
      [ Mencion (Just "doc") Nothing (Just COM) Nothing 0
      | tiene "doc"
      ]

    kimura =
      [ Mencion (Just "Kimura") (Just (PersonaId "kimura")) (Just COM) Nothing 0
      | tiene "kimura"
      ]

    irene =
      [ Mencion (Just "Irene") (Just (PersonaId "valcarcel")) Nothing Nothing 0
      | tiene "irene"
      ]

tipoMencion :: [(TipoProblema, Text)] -> TipoProblema
tipoMencion menciones
  | any ((== AliasAmbiguo) . fst) menciones = AliasAmbiguo
  | otherwise = AliasUsado

severidadMencion :: [(TipoProblema, Text)] -> Severidad
severidadMencion menciones
  | any ((== AliasAmbiguo) . fst) menciones = Media
  | otherwise = Baja

idEvento :: Int -> Text
idEvento n = "bit-" <> pad6 n

conEvidencia :: [Text] -> Problema -> Problema
conEvidencia ids p = p { pEvidencia = ids }
