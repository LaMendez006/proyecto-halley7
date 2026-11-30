{-# LANGUAGE OverloadedStrings #-}

-- | Parser de radio.txt.
--
-- Los mensajes pueden venir partidos en varias líneas: se unen al mensaje
-- anterior. El hablante se resuelve contra la tabla de identidad; "jefe" y
-- "Luka" se registran como alias usados y "doc"/"la doctora" quedan
-- ambiguos si aparecen como hablante.
module Parser.Radio
  ( parseRadio
  ) where

import Data.List (foldl')
import Data.Text (Text)
import qualified Data.Text as T
import Data.Time (UTCTime (..), secondsToDiffTime)
import Tipos
import Persona
import Hora
import CSV

parseRadio :: TablaIdentidad -> Text -> ([Problema], [Evento])
parseRadio tabla txt =
  let (problemasGrupos, grupos) = agrupar txt
      (problemas, eventos) = foldl' paso ([], []) grupos
      paso (ps, es) grupo =
        let (psNuevos, esNuevos) = parseGrupo tabla grupo
        in (reverse psNuevos ++ ps, reverse esNuevos ++ es)
  in (problemasGrupos ++ reverse problemas, reverse eventos)

-- ---------------------------------------------------------------------
-- Agrupación de líneas
-- ---------------------------------------------------------------------

agrupar :: Text -> ([Problema], [(Int, [Text])])
agrupar txt =
  let (actual, grupos, problemas) =
        foldl' agregar (Nothing, [], []) (zip [1 ..] (T.lines txt))
      (_, gruposFinales, problemasFinales) = cerrar (actual, grupos, problemas)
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
           problema Radio n Corrupto
             "continuación de radio sin mensaje anterior" texto Media : problemas)
  where
    texto = T.strip linea

cerrar
  :: (Maybe (Int, [Text]), [(Int, [Text])], [Problema])
  -> (Maybe (Int, [Text]), [(Int, [Text])], [Problema])
cerrar (Nothing, grupos, problemas) = (Nothing, grupos, problemas)
cerrar (Just grupo, grupos, problemas) =
  (Nothing, grupo : grupos, problemas)

esInicio :: Text -> Bool
esInicio = T.isPrefixOf "["

esEncabezado :: Text -> Bool
esEncabezado linea = "CONSOLA DE RADIO" `T.isInfixOf` T.toUpper linea

-- ---------------------------------------------------------------------
-- Un mensaje lógico
-- ---------------------------------------------------------------------

parseGrupo :: TablaIdentidad -> (Int, [Text]) -> ([Problema], [Evento])
parseGrupo _ (n, []) =
  ([problema Radio n Corrupto "mensaje vacío" "" Media], [])
parseGrupo tabla (n, primera : resto) =
  case parseCabecera primera of
    Nothing ->
      ([problema Radio n Corrupto
          "se esperaba [HH:MM] Hablante: mensaje"
          crudo Media], [])
    Just (horaTxt, hablante, mensajeInicial) ->
      let eid = idEvento n
          mensaje = T.unwords
            (filter (not . T.null) (mensajeInicial : map T.strip resto))
          (persona, _) = resolverDetallado tabla hablante
          horaEv = case parseHHMMdospuntos diaDelCaso horaTxt of
            Right hora -> Exacta hora
            Left _     -> HoraDesconocida
          modulo = moduloDeMensaje hablante mensaje
          menciones = mencionesDeRadio mensaje
          incidencias = incidenciasDe horaEv persona hablante
          estado = estadoDe horaEv persona
          problemasNuevos =
            [ conEvidencia [eid] $
                problema Radio n (tipoIncidencia incidencias)
                  (T.intercalate "; " (map snd incidencias))
                  crudo (severidadIncidencia incidencias)
            | not (null incidencias)
            ]
          evento = Evento
            { evId = eid
            , evFuente = Radio
            , evOrigen = Archivo
            , evLinea = n
            , evHora = horaEv
            , evHoraOriginal = horaTxt
            , evPersonaTexto = Just hablante
            , evPersona = Just persona
            , evTipo = MensajeRadio hablante mensaje modulo menciones
            , evEstado = estado
            , evCrudo = crudo
            }
      in (problemasNuevos, [evento])
  where
    crudo = T.intercalate " " (map T.strip (primera : resto))

parseCabecera :: Text -> Maybe (Text, Text, Text)
parseCabecera linea = do
  resto <- T.stripPrefix "[" (T.strip linea)
  let (horaTxt, trasHora0) = T.breakOn "]" resto
  trasHora <- T.stripPrefix "]" trasHora0
  let (hablanteTxt, trasHablante0) = T.breakOn ":" trasHora
  trasHablante <- T.stripPrefix ":" trasHablante0
  let hablante = T.strip hablanteTxt
      mensaje = T.strip trasHablante
  if T.null hablante
    then Nothing
    else Just (T.strip horaTxt, hablante, mensaje)

-- ---------------------------------------------------------------------
-- Identidad e incidencias
-- ---------------------------------------------------------------------

incidenciasDe :: HoraEvidencia -> Persona -> Text -> [(TipoProblema, Text)]
incidenciasDe hora persona hablante =
  horaInvalida ++ alias
  where
    horaInvalida =
      [ (HoraFormatoRaro, "hora de radio inválida")
      | hora == HoraDesconocida
      ]

    alias =
      case persona of
        Ambigua ids ->
          [ ( AliasAmbiguo
            , "hablante ambiguo: " <> hablante <> " -> "
              <> T.intercalate ", " (map personaIdTexto ids)
            )
          ]
        Desconocida _ ->
          [(Corrupto, "hablante desconocido: " <> hablante)]
        Conocida _ | aliasRegistrable hablante ->
          [(AliasUsado, "alias usado: " <> hablante)]
        _ -> []

estadoDe :: HoraEvidencia -> Persona -> EstadoEvento
estadoDe HoraDesconocida _ = EstadoCorrupto
estadoDe _ (Ambigua _) = EstadoAmbiguo
estadoDe _ (Desconocida _) = EstadoSospechoso
estadoDe _ _ = EstadoValido

tipoIncidencia :: [(TipoProblema, Text)] -> TipoProblema
tipoIncidencia incidencias
  | any ((== HoraFormatoRaro) . fst) incidencias = HoraFormatoRaro
  | any ((== AliasAmbiguo) . fst) incidencias = AliasAmbiguo
  | any ((== Corrupto) . fst) incidencias = Corrupto
  | otherwise = AliasUsado

severidadIncidencia :: [(TipoProblema, Text)] -> Severidad
severidadIncidencia incidencias
  | any ((`elem` [HoraFormatoRaro, Corrupto]) . fst) incidencias = Alta
  | any ((== AliasAmbiguo) . fst) incidencias = Media
  | otherwise = Baja

-- | Solo los alias que el catálogo pide registrar. Los apellidos
-- ("Petrov", "Okafor") son formas normales de nombrar a la persona.
aliasRegistrable :: Text -> Bool
aliasRegistrable hablante =
  normalizarNombre hablante `elem`
    ["jefe", "luka", "irene", "doc", "la doctora"]

-- | El mensaje no ubica al hablante por defecto. Solo Petrov, que es el
-- radiooperador, está en RAD; los demás necesitan decirlo en el texto.
moduloDeMensaje :: Text -> Text -> Maybe Modulo
moduloDeMensaje hablante mensaje
  | normalizarNombre hablante == "petrov" = Just RAD
  | otherwise = ubicacionPorTexto (normalizarNombre mensaje)

ubicacionPorTexto :: Text -> Maybe Modulo
ubicacionPorTexto n
  | any (`T.isInfixOf` n)
      [ "voy para dormitorios"
      , "voy para el dormitorio"
      , "estoy en dormitorios"
      , "estoy en el dormitorio"
      ] = Just DOR
  | any (`T.isInfixOf` n)
      [ "voy para el comedor"
      , "estoy en el comedor"
      ] = Just COM
  | any (`T.isInfixOf` n)
      [ "voy para laboratorio a"
      , "voy para el laboratorio a"
      , "estoy en laboratorio a"
      , "estoy en el laboratorio a"
      ] = Just LabA
  | any (`T.isInfixOf` n)
      [ "voy para laboratorio b"
      , "voy para el laboratorio b"
      , "estoy en laboratorio b"
      , "estoy en el laboratorio b"
      ] = Just LabB
  | any (`T.isInfixOf` n)
      [ "voy para generadores"
      , "voy para los generadores"
      , "estoy en generadores"
      , "estoy en los generadores"
      ] = Just GEN
  | any (`T.isInfixOf` n)
      [ "voy para radio"
      , "voy para la radio"
      , "estoy en radio"
      , "estoy en la radio"
      ] = Just RAD
  | any (`T.isInfixOf` n)
      [ "voy para el almacen"
      , "estoy en el almacen"
      ] = Just ALM
  | any (`T.isInfixOf` n)
      [ "voy para el exterior"
      , "estoy en el exterior"
      ] = Just EXT
  | otherwise = Nothing

-- | Menciones que Prolog convierte en posiciones de otras personas.
-- El mensaje de 02:24 habla de lo que pasó "a la una y media".
mencionesDeRadio :: Text -> [Mencion]
mencionesDeRadio mensaje =
  doctoraEnB ++ ireneEnGeneradores
  where
    n = normalizarNombre mensaje

    doctoraEnB =
      [ Mencion (Just "la doctora") Nothing (Just LabB) Nothing 0
      | "la doctora" `T.isInfixOf` n
      , " en el b" `T.isInfixOf` n
      ]

    ireneEnGeneradores =
      [ Mencion (Just "Irene") (Just (PersonaId "valcarcel")) (Just GEN)
          (Just (horaDelDia 1 30)) 10
      | "la deje en generadores" `T.isInfixOf` n
      ]

horaDelDia :: Int -> Int -> UTCTime
horaDelDia h m =
  UTCTime diaDelCaso
    (secondsToDiffTime (fromIntegral (h * 3600 + m * 60 :: Int)))

idEvento :: Int -> Text
idEvento n = "rad-" <> pad6 n

conEvidencia :: [Text] -> Problema -> Problema
conEvidencia ids p = p { pEvidencia = ids }
