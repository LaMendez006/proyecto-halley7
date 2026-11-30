{-# LANGUAGE OverloadedStrings #-}
module Main (main) where

import Data.Aeson (Value (..), toJSON)
import qualified Data.Aeson.Key as Key
import qualified Data.Aeson.KeyMap as KM
import qualified Data.ByteString as BS
import Data.Either (isLeft)
import Data.Foldable (toList)
import Data.List (elemIndex, find)
import qualified Data.Map.Strict as M
import Data.Maybe (isJust, listToMaybe)
import Data.Text (Text)
import qualified Data.Text as T
import Data.Time (UTCTime (..), fromGregorian, secondsToDiffTime)
import Test.Hspec

import Hora
import Tipos
import Persona
import Referencia
import Json
import Codificacion
import Parser.Tarjetas
import Parser.Presencia
import Parser.Temperatura
import Parser.Energia
import Parser.Radio
import Parser.Bitacora
import Validacion
import Timeline
import Integrador

-- | Hora del 14/06/2041 en UTC, para escribir los resultados esperados.
del14 :: Integer -> Integer -> Integer -> UTCTime
del14 h m s = UTCTime (fromGregorian 2041 6 14) (secondsToDiffTime (h * 3600 + m * 60 + s))

del12 :: Integer -> Integer -> Integer -> UTCTime
del12 h m s = UTCTime (fromGregorian 2041 6 12) (secondsToDiffTime (h * 3600 + m * 60 + s))

personalCSV :: Text
personalCSV = T.unlines
  [ "tarjeta,nombre,cargo,accesos"
  , "JS-01,Tomás Okafor,Jefe de estación,P2 P3 P4 P5 P7 P8"
  , "DV-02,Daniel Vidal,Médico,P2 P3"
  , "MR-03,Marta Ruiz,Ingeniera eléctrica,P2 P4 P5 P7"
  , "LP-04,Lucas Petrov,Radiooperador,P2 P5 P7"
  , "AK-05,Aiko Kimura,Bióloga,P2 P3"
  , "IV-07,Irene Valcárcel,Glacióloga,P2 P3 P4"
  ]

estacionCSV :: Text
estacionCSV = T.unlines
  [ "puerta,modulo_1,modulo_2,lector_tarjeta"
  , "P1,COM,DOR,no"
  , "P2,DOR,LAB-A,si"
  , "P3,LAB-A,LAB-B,si"
  , "P4,LAB-B,GEN,si"
  , "P5,GEN,RAD,si"
  , "P6,RAD,COM,no"
  , "P7,GEN,ALM,si"
  , "P8,ALM,EXT,si"
  ]

tarjetasCSV :: Text
tarjetasCSV = T.unlines
  [ "fecha_hora,tarjeta,puerta,desde,hacia,resultado"
  , "2041-06-14T00:12:04,IV-07,P2,DOR,LAB-A,OK"
  , "2041-06-14T00:30:41,IV-07,P3,LAB-A,LAB-B,OK"
  , "2041-06-14T01:08:15,MR-03,P5,RAD,GEN,OK"
  , "2041-06-14T01:20:33,IV-07,P4,LAB-B,GEN,OK"
  , "2041-06-14T01:20:33,IV-07,P4,LAB-B,GEN,OK"
  , "2041-06-14T01:35:02,MR-03,P5,GEN,RAD,OK"
  , "2041-06-14T0#:4?:1?,AK-0?,P2,DO"
  , "2041-06-14T01:39:47,LP-04,P7,GEN,ALM,OK"
  , "2041-06-14T02:18:10,DV-02,P2,DOR,LAB-A,OK"
  , "2041-06-14T02:22:36,DV-02,P3,LAB-A,LAB-B,OK"
  , "2041-06-14T02:30:12,AK-05,P2,DOR,LAB-A,OK"
  , "2041-06-14T02:40:05,DV-02,P4,LAB-B,GEN,DENEGADO"
  , "2041-06-14T02:41:20,DV-02,P3,LAB-B,LAB-A,OK"
  ]

presenciaCSV :: Text
presenciaCSV = T.unlines
  [ "hora;modulo;personas"
  , "01.30;COM;1"
  , "01.30;DOR;2"
  , "01.30;LAB-A;0"
  , "01.30;LAB_B;0"
  , "01.30;GEN;2"
  , "01.30;RAD;1"
  , "01.30;ALM;0"
  , "01.40;*;SIN_ENERGIA"
  , "02.20;COM;1"
  , "02.20;DOR;1"
  , "02.20;LAB-A;1"
  , "02.20;LAB-B;0"
  , "02.20;GEN;0"
  , "02.20;RAD;2"
  , "02.20;ALM;0"
  ]

temperaturaCSV :: Text
temperaturaCSV = T.unlines
  [ "epoch,sensor,celsius"
  , "2254786200,T-ALM,12.0"
  , "2254786200,T-EXT,-38.2"
  , "2254786800,T-ALM,12.1"
  , "2254786800,T-EXT,-38.4"
  , "2254787400,T-ALM,11.8"
  , "2254787400,T-EXT,-38.9"
  , "2254787700,T-ALM,2.9"
  , "2254787700,T-EXT,-39.0"
  , "2254788000,T-ALM,-6.3"
  , "2254788000,T-EXT,-39.1"
  , "2254788600,T-ALM,-7.1"
  , "2254788600,T-EXT,-39.3"
  , "2254789200,T-ALM,-7.4"
  , "2254789200,T-EXT,-39.2"
  ]

energiaJSON :: Text
energiaJSON = T.unlines
  [ "{"
  , "  \"estacion\": \"Halley-7\","
  , "  \"registros\": ["
  , "    {\"ts\": \"2041-06-14T01:30:00\", \"tipo\": \"lectura\","
  , "     \"consumo_kw\": {\"COM\": 2.1, \"DOR\": 1.4, \"LAB-A\": 0.3,"
  , "                     \"LAB-B\": 0.9, \"GEN\": 5.2, \"RAD\": 1.1, \"ALM\": 0.2}},"
  , "    {\"ts\": \"2041-06-14T01:40:00\", \"tipo\": \"corte\","
  , "     \"afecta\": [\"COM\", \"DOR\", \"LAB-A\", \"LAB-B\", \"GEN\", \"ALM\"],"
  , "     \"nota\": \"RAD continua con baterias\"},"
  , "    {\"ts\": \"2041-06-14T02:15:00\", \"tipo\": \"restablecido\"},"
  , "    {\"ts\": \"2041-06-14T02:20:00\", \"tipo\": \"lectura\","
  , "     \"consumo_kw\": {\"COM\": 2.3, \"DOR\": 1.2, \"LAB-A\": 0.6,"
  , "                     \"LAB-B\": 0.9, \"GEN\": 4.8, \"RAD\": 1.3, \"ALM\": 0.4}}"
  , "  ]"
  , "}"
  ]

radioTXT :: Text
radioTXT = T.unlines
  [ "TRANSCRIPCIÓN AUTOMÁTICA - CONSOLA DE RADIO HALLEY-7 - 14/06/2041"
  , "[00:52] Petrov: Okafor, aquí radio. La doctora sigue en el B, dice que no la esperen para la"
  , "cena."
  , "[01:27] Okafor: Doc, ¿puedes revisar a Kimura? Tiene fiebre."
  , "[01:28] Vidal: Voy para dormitorios."
  , "[01:47] Petrov: Se fue la luz. Otra vez."
  , "[02:00] Petrov: Okafor, ¿me copias? Sigo sin luz aquí en radio."
  , "[02:23] jefe: Volvió la energía. ¿Alguien ha visto a Irene?"
  , "[02:24] Marta Ruiz: La dejé en generadores a la una y media. Estaba bien."
  , "[02:31] Luka: Durante el corte escuché la puerta exterior. Pensé que era el viento."
  ]

bitacoraTXT :: Text
bitacoraTXT = T.unlines
  [ "BITÁCORA DEL JEFE DE ESTACIÓN (manuscrita, digitalizada)"
  , "12/06 - Día 4. Petrov dice que perdió su tarjeta de acceso. Le haré una nueva cuando pase la"
  , "tormenta."
  , "13/06 - Día 5. La doctora Valcárcel insiste otra vez en salir a revisar la antena del sur. Le"
  , "dije que no hasta que pase la tormenta."
  , "14/06 - Día 6, 01:50 aprox. Sin luz otra vez. Escribo con linterna en el comedor. Kimura con"
  , "fiebre, el doc está con ella."
  , "14/06 - Día 6, 03:00. Irene no aparece. Revisamos todos los módulos. La puerta exterior estaba"
  , "cerrada, pero el almacén estaba helado."
  ]

eventoEjemplo :: Evento
eventoEjemplo = Evento
  { evId = "tarj-000005"
  , evFuente = Tarjetas
  , evOrigen = Archivo
  , evLinea = 5
  , evHora = Exacta (del14 1 20 33)
  , evHoraOriginal = "2041-06-14T01:20:33"
  , evPersonaTexto = Just "IV-07"
  , evPersona = Just (Conocida (PersonaId "valcarcel"))
  , evTipo = AccesoTarjeta (Tarjeta "IV-07") (Puerta 4) LabB GEN Concedido
  , evEstado = EstadoValido
  , evCrudo = "2041-06-14T01:20:33,IV-07,P4,LAB-B,GEN,OK"
  }

problemaEjemplo :: Problema
problemaEjemplo = Problema
  { pId = "prob-tarjetas-006"
  , pFuente = Tarjetas
  , pLinea = 6
  , pTipo = Duplicado
  , pDescripcion = "fila repetida"
  , pCrudo = "2041-06-14T01:20:33,IV-07,P4,LAB-B,GEN,OK"
  , pSeveridad = Media
  , pEvidencia = ["tarj-000005"]
  }

campo :: Text -> Value -> Maybe Value
campo k (Object o) = KM.lookup (Key.fromText k) o
campo _ _ = Nothing

eventoPorId :: Text -> [Evento] -> Maybe Evento
eventoPorId eid = find ((== eid) . evId)

problemaPorTipo :: TipoProblema -> [Problema] -> Maybe Problema
problemaPorTipo tipo = find ((== tipo) . pTipo)

mencionesDeEvento :: Evento -> [Value]
mencionesDeEvento e =
  case campo "datos" (eventoAJson e) >>= campo "menciones" of
    Just (Array xs) -> toList xs
    _               -> []

main :: IO ()
main = hspec $ do
  describe "Hora" $ do
    describe "parseEpoch" $ do
      it "2254786200 es 01:30 UTC del 14/06/2041" $
        parseEpoch 2254786200 `shouldBe` del14 1 30 0
      it "los extremos de la caída de temperatura: 01:50 y 02:00" $ do
        parseEpoch 2254787400 `shouldBe` del14 1 50 0
        parseEpoch 2254788000 `shouldBe` del14 2 0 0

    describe "parseHHMMpunto" $ do
      it "convierte 01.30" $
        parseHHMMpunto diaDelCaso "01.30" `shouldBe` Right (del14 1 30 0)
      it "acepta medianoche" $
        parseHHMMpunto diaDelCaso "00.00" `shouldBe` Right (del14 0 0 0)
      it "acepta un dígito (1.5 es 01:05)" $
        parseHHMMpunto diaDelCaso "1.5" `shouldBe` Right (del14 1 5 0)
      it "rechaza una hora inválida (25.99)" $
        parseHHMMpunto diaDelCaso "25.99" `shouldSatisfy` isLeft
      it "rechaza texto corrupto" $
        parseHHMMpunto diaDelCaso "0#.4?" `shouldSatisfy` isLeft

    describe "parseHHMMdospuntos" $
      it "convierte 01:47" $
        parseHHMMdospuntos diaDelCaso "01:47" `shouldBe` Right (del14 1 47 0)

    describe "parseIsoSinZona" $ do
      it "convierte una hora de tarjeta" $
        parseIsoSinZona "2041-06-14T01:20:33" `shouldBe` Right (del14 1 20 33)
      it "rechaza la fila corrupta" $
        parseIsoSinZona "2041-06-14T0#:4?:1?" `shouldSatisfy` isLeft

  describe "Codificacion" $
    it "decodifica UTF-8 con acentos (no la codificación local de Windows)" $
      decodificarUtf8 (BS.pack [0x54, 0x6F, 0x6D, 0xC3, 0xA1, 0x73])
        `shouldBe` Right "Tomás"

  describe "Persona" $ do
    let tabla = tablaIdentidad personasBase

    it "no colapsa un alias ambiguo aunque falte una persona" $
      resolver (tablaIdentidad []) "doc" `shouldBe`
        Ambigua [PersonaId "vidal", PersonaId "valcarcel"]

    it "normaliza acentos, mayúsculas y puntuación" $
      normalizarNombre "  Tomás   Okafor: " `shouldBe` "tomas okafor"

    it "resuelve el alias jefe" $
      resolver tabla "jefe" `shouldBe` Conocida (PersonaId "okafor")

    it "resuelve el alias Luka" $
      resolver tabla "Luka" `shouldBe` Conocida (PersonaId "petrov")

    it "resuelve el nombre completo Marta Ruiz" $
      resolver tabla "Marta Ruiz" `shouldBe` Conocida (PersonaId "ruiz")

    it "deja doc como ambiguo, sin elegir al azar" $
      resolver tabla "Doc:" `shouldBe`
        Ambigua [PersonaId "vidal", PersonaId "valcarcel"]

    it "deja la doctora como ambigua" $
      resolver tabla "la doctora" `shouldBe`
        Ambigua [PersonaId "vidal", PersonaId "valcarcel"]

    it "no inventa una persona desconocida" $
      resolver tabla "Nadie" `shouldBe` Desconocida "Nadie"

    it "registra AliasUsado al resolver jefe" $
      resolverDetallado tabla "jefe" `shouldBe`
        (Conocida (PersonaId "okafor"), Just AliasUsado)

    it "registra AliasAmbiguo al resolver doc" $
      resolverDetallado tabla "doc" `shouldBe`
        (Ambigua [PersonaId "vidal", PersonaId "valcarcel"], Just AliasAmbiguo)

    it "asocia la tarjeta IV-07 con Valcárcel" $
      personaDeTarjeta tabla (Tarjeta "IV-07") `shouldBe` Just (PersonaId "valcarcel")

    it "marca la tarjeta LP-04 como perdida desde el 12/06" $
      tarjetaPerdida tabla (Tarjeta "LP-04") `shouldBe` Just (fromGregorian 2041 6 12)

    it "aplica los permisos de acceso" $ do
      tieneAcceso tabla (PersonaId "valcarcel") (Puerta 3) `shouldBe` True
      tieneAcceso tabla (PersonaId "valcarcel") (Puerta 7) `shouldBe` False
      tieneAcceso tabla (PersonaId "valcarcel") (Puerta 8) `shouldBe` False

  describe "Referencia" $ do
    it "lee las seis personas de personal.csv" $ do
      let (problemas, personas) = parsePersonal personalCSV
      problemas `shouldBe` []
      personas `shouldMatchList` personasBase

    it "lee las ocho puertas de estacion.csv" $ do
      let (problemas, tabla) = parseEstacion estacionCSV
      problemas `shouldBe` []
      length (conexiones tabla) `shouldBe` 8

    it "encuentra la conexión y el lector de P2" $
      let (_, tabla) = parseEstacion estacionCSV
      in conexionDePuerta tabla (Puerta 2) `shouldBe`
           Just (Conexion (Puerta 2) DOR LabA True)

    it "calcula los vecinos de DOR" $
      let (_, tabla) = parseEstacion estacionCSV
      in vecinosDe tabla DOR `shouldMatchList` [COM, LabA]

    it "normaliza LAB_B y registra el nombre alterno" $ do
      let (problemas, tabla) =
            parseEstacion "puerta,modulo_1,modulo_2,lector_tarjeta\nP3,LAB-A,LAB_B,si"
      map pTipo problemas `shouldContain` [ModuloNombreAlterno]
      case conexionDePuerta tabla (Puerta 3) of
        Just c  -> cModulo2 c `shouldBe` LabB
        Nothing -> expectationFailure "no se leyó la conexión P3"

    it "registra una fila de estación incompleta" $ do
      let (problemas, _) =
            parseEstacion "puerta,modulo_1,modulo_2,lector_tarjeta\nP2,DOR"
      map pTipo problemas `shouldContain` [Corrupto]

    it "registra una puerta de acceso desconocida sin perder la persona" $ do
      let (problemas, personas) = parsePersonal
            "tarjeta,nombre,cargo,accesos\nJS-01,Tomás Okafor,Jefe,P2 P9"
      map pTipo problemas `shouldContain` [Corrupto]
      length personas `shouldBe` 1

  describe "Parser.Tarjetas" $ do
    let tabla = construirIdentidad personasBase
        (problemas, eventos) = parseTarjetas tabla tarjetasCSV

    it "lee 12 eventos y registra 3 problemas" $ do
      length eventos `shouldBe` 12
      map pTipo problemas `shouldMatchList`
        [Duplicado, Corrupto, TarjetaSospechosa]

    it "asocia la tarjeta IV-07 con Valcárcel" $
      fmap evPersona (eventoPorId "tarj-000002" eventos) `shouldBe`
        Just (Just (Conocida (PersonaId "valcarcel")))

    it "no crea un evento para la línea duplicada" $ do
      eventoPorId "tarj-000006" eventos `shouldBe` Nothing
      fmap pEvidencia (problemaPorTipo Duplicado problemas) `shouldBe`
        Just ["tarj-000005"]

    it "conserva la fila corrupta como evento con estado corrupto" $ do
      let encontrado = eventoPorId "tarj-000008" eventos
      fmap evEstado encontrado `shouldBe` Just EstadoCorrupto
      fmap evHora encontrado `shouldBe` Just HoraDesconocida
      case encontrado of
        Just e -> case evTipo e of
          AccesoIlegible _ -> pure ()
          otro -> expectationFailure ("tipo inesperado: " ++ show otro)
        Nothing -> expectationFailure "no se guardó el evento corrupto"

    it "marca LP-04 como sospechosa y cita su evento" $ do
      let encontrado = eventoPorId "tarj-000009" eventos
      fmap evEstado encontrado `shouldBe` Just EstadoSospechoso
      fmap evPersona encontrado `shouldBe`
        Just (Just (Conocida (PersonaId "petrov")))
      fmap pEvidencia (problemaPorTipo TarjetaSospechosa problemas) `shouldBe`
        Just ["tarj-000009"]

    it "conserva el DENEGADO como evento válido" $ do
      let encontrado = eventoPorId "tarj-000013" eventos
      fmap evEstado encontrado `shouldBe` Just EstadoValido
      fmap (campo "modulo" . eventoAJson) encontrado `shouldBe`
        Just (Just (String "LAB-B"))
      case fmap evTipo encontrado of
        Just (AccesoTarjeta _ _ _ _ Denegado) -> pure ()
        otro -> expectationFailure ("tipo inesperado: " ++ show otro)

    it "marca una tarjeta no catalogada como sospechosa" $ do
      let (ps, es) = parseTarjetas tabla
            "fecha_hora,tarjeta,puerta,desde,hacia,resultado\n\
            \2041-06-14T03:00:00,ZZ-99,P2,DOR,LAB-A,OK"
      map pTipo ps `shouldContain` [TarjetaSospechosa]
      fmap evEstado (eventoPorId "tarj-000002" es) `shouldBe`
        Just EstadoSospechoso

    it "registra una hora corrupta sin inventar la hora" $ do
      let (ps, es) = parseTarjetas tabla
            "fecha_hora,tarjeta,puerta,desde,hacia,resultado\n\
            \2041-06-14T0#:4?:1?,AK-05,P2,DOR,LAB-A,OK"
      map pTipo ps `shouldContain` [Corrupto]
      fmap evHora (eventoPorId "tarj-000002" es) `shouldBe`
        Just HoraDesconocida

    it "no guarda el CR de Windows en la línea cruda" $ do
      let (_, es) = parseTarjetas tabla
            "fecha_hora,tarjeta,puerta,desde,hacia,resultado\r\n\
            \2041-06-14T00:12:04,IV-07,P2,DOR,LAB-A,OK\r\n"
      fmap evCrudo (eventoPorId "tarj-000002" es) `shouldBe`
        Just "2041-06-14T00:12:04,IV-07,P2,DOR,LAB-A,OK"

    it "procesa el tarjetas.csv real" $ do
      bytes <- BS.readFile "../data/entrada/tarjetas.csv"
      case decodificarUtf8 bytes of
        Left errorDecodificacion ->
          expectationFailure (T.unpack errorDecodificacion)
        Right contenido -> do
          let (ps, es) = parseTarjetas tabla contenido
          length es `shouldBe` 12
          length ps `shouldBe` 3

  describe "Parser.Presencia" $ do
    let (problemas, eventos) = parsePresencia presenciaCSV

    it "lee 15 eventos y registra separador y LAB_B" $ do
      length eventos `shouldBe` 15
      map pTipo problemas `shouldMatchList`
        [SeparadorDistinto, ModuloNombreAlterno]

    it "normaliza 01.30 a UTC" $
      fmap evHora (eventoPorId "pres-000002" eventos) `shouldBe`
        Just (Exacta (del14 1 30 0))

    it "lee el conteo de COM" $
      fmap evTipo (eventoPorId "pres-000002" eventos) `shouldBe`
        Just (ConteoPersonas COM 1)

    it "normaliza LAB_B y cita el evento" $ do
      let encontrado = eventoPorId "pres-000005" eventos
      fmap evTipo encontrado `shouldBe` Just (ConteoPersonas LabB 0)
      fmap pEvidencia (problemaPorTipo ModuloNombreAlterno problemas) `shouldBe`
        Just ["pres-000005"]

    it "conserva la fila SIN_ENERGIA como evento" $ do
      let encontrado = eventoPorId "pres-000009" eventos
      fmap evTipo encontrado `shouldBe` Just PresenciaSinEnergia
      fmap evHora encontrado `shouldBe` Just (Exacta (del14 1 40 0))

    it "lee el bloque de 02.20" $
      fmap evTipo (eventoPorId "pres-000010" eventos) `shouldBe`
        Just (ConteoPersonas COM 1)

    it "separa la línea fusionada en dos eventos" $ do
      let (ps, es) = parsePresencia
            "hora;modulo;personas\nDOR;201.30;LAB-A;0"
      length es `shouldBe` 2
      map pTipo ps `shouldMatchList` [SeparadorDistinto, LineaFusionada]
      fmap evTipo (eventoPorId "pres-000002" es) `shouldBe`
        Just (ConteoPersonas DOR 2)
      fmap evTipo (eventoPorId "pres-000002-b" es) `shouldBe`
        Just (ConteoPersonas LabA 0)
      fmap pEvidencia (problemaPorTipo LineaFusionada ps) `shouldBe`
        Just ["pres-000002", "pres-000002-b"]

    it "deja en estado sospechoso las filas fusionadas" $ do
      let (_, es) = parsePresencia
            "hora;modulo;personas\nDOR;201.30;LAB-A;0"
      fmap evEstado (eventoPorId "pres-000002" es) `shouldBe`
        Just EstadoSospechoso
      fmap evEstado (eventoPorId "pres-000002-b" es) `shouldBe`
        Just EstadoSospechoso

    it "registra horas, módulos y conteos corruptos" $ do
      let (ps, es) = parsePresencia
            "hora;modulo;personas\n01.99;COM;1\n01.30;LAB_Z;1\n01.30;COM;x"
      length (filter ((== Corrupto) . pTipo) ps) `shouldBe` 3
      length (filter ((== EstadoCorrupto) . evEstado) es) `shouldBe` 3
      case eventoPorId "pres-000002" es of
        Just e -> evTipo e `shouldBe` PresenciaIlegible "01.99;COM;1"
        Nothing -> expectationFailure "no se guardó el evento corrupto"

    it "procesa el presencia.csv real" $ do
      bytes <- BS.readFile "../data/entrada/presencia.csv"
      case decodificarUtf8 bytes of
        Left errorDecodificacion ->
          expectationFailure (T.unpack errorDecodificacion)
        Right contenido -> do
          let (ps, es) = parsePresencia contenido
          length es `shouldBe` 15
          length ps `shouldBe` 2

  describe "Parser.Temperatura" $ do
    let (problemas, eventos) = parseTemperatura temperaturaCSV

    it "lee 14 lecturas sin problemas" $ do
      length eventos `shouldBe` 14
      problemas `shouldBe` []

    it "convierte el epoch de la primera lectura de ALM" $ do
      let encontrado = eventoPorId "temp-000002" eventos
      fmap evHora encontrado `shouldBe` Just (Exacta (del14 1 30 0))
      fmap evTipo encontrado `shouldBe` Just (LecturaTemperatura TAlm 12.0)

    it "separa la lectura exterior" $
      fmap evTipo (eventoPorId "temp-000003" eventos) `shouldBe`
        Just (LecturaTemperatura TExt (-38.2))

    it "convierte 2254787400 a 01:50" $
      fmap evHora (eventoPorId "temp-000006" eventos) `shouldBe`
        Just (Exacta (del14 1 50 0))

    it "conserva la caída fuerte de ALM" $ do
      fmap evTipo (eventoPorId "temp-000008" eventos) `shouldBe`
        Just (LecturaTemperatura TAlm 2.9)
      fmap evTipo (eventoPorId "temp-000010" eventos) `shouldBe`
        Just (LecturaTemperatura TAlm (-6.3))

    it "registra filas con epoch, sensor o celsius inválido" $ do
      let (ps, es) = parseTemperatura
            "epoch,sensor,celsius\nabc,T-ALM,1.0\n2254786200,T-X,1.0\n2254786200,T-ALM,xx"
      length (filter ((== Corrupto) . pTipo) ps) `shouldBe` 3
      length (filter ((== EstadoCorrupto) . evEstado) es) `shouldBe` 3
      case eventoPorId "temp-000002" es of
        Just e -> evTipo e `shouldBe` TemperaturaIlegible "abc,T-ALM,1.0"
        Nothing -> expectationFailure "no se guardó la lectura corrupta"

    it "procesa el temperatura.csv real" $ do
      bytes <- BS.readFile "../data/entrada/temperatura.csv"
      case decodificarUtf8 bytes of
        Left errorDecodificacion ->
          expectationFailure (T.unpack errorDecodificacion)
        Right contenido -> do
          let (ps, es) = parseTemperatura contenido
          length es `shouldBe` 14
          ps `shouldBe` []

  describe "Parser.Energia" $ do
    let (problemas, eventos) = parseEnergia energiaJSON

    it "lee 4 registros sin problemas" $ do
      length eventos `shouldBe` 4
      problemas `shouldBe` []

    it "lee la lectura de consumo de 01:30" $ do
      let encontrado = eventoPorId "ene-000001" eventos
      fmap evHora encontrado `shouldBe` Just (Exacta (del14 1 30 0))
      case fmap evTipo encontrado of
        Just (ConsumoElectrico pares) -> do
          length pares `shouldBe` 7
          (COM, 2.1) `elem` pares `shouldBe` True
          (RAD, 1.1) `elem` pares `shouldBe` True
        otro -> expectationFailure ("tipo inesperado: " ++ show otro)

    it "lee el corte con sus módulos y la nota" $ do
      let encontrado = eventoPorId "ene-000002" eventos
      fmap evHora encontrado `shouldBe` Just (Exacta (del14 1 40 0))
      fmap evTipo encontrado `shouldBe`
        Just (CorteEnergia [COM, DOR, LabA, LabB, GEN, ALM]
                (Just "RAD continua con baterias"))

    it "lee el restablecimiento de 02:15" $ do
      let encontrado = eventoPorId "ene-000003" eventos
      fmap evHora encontrado `shouldBe` Just (Exacta (del14 2 15 0))
      fmap evTipo encontrado `shouldBe` Just EnergiaRestablecida

    it "lee la lectura de 02:20" $
      fmap evHora (eventoPorId "ene-000004" eventos) `shouldBe`
        Just (Exacta (del14 2 20 0))

    it "registra un JSON inválido" $ do
      let (ps, es) = parseEnergia "{ no es json"
      length ps `shouldBe` 1
      es `shouldBe` []

    it "registra la falta de 'registros'" $ do
      let (ps, es) = parseEnergia "{\"estacion\":\"Halley-7\"}"
      map pTipo ps `shouldContain` [Corrupto]
      es `shouldBe` []

    it "conserva un registro ilegible como evento corrupto" $ do
      let (ps, es) = parseEnergia
            "{\"registros\":[{\"ts\":\"mal\",\"tipo\":\"lectura\",\"consumo_kw\":{}}]}"
      map pTipo ps `shouldContain` [Corrupto]
      case eventoPorId "ene-000001" es of
        Just e -> do
          evEstado e `shouldBe` EstadoCorrupto
          evHora e `shouldBe` HoraDesconocida
        Nothing -> expectationFailure "no se guardó el evento corrupto"

    it "conserva los módulos válidos de un corte parcial" $ do
      let (ps, es) = parseEnergia
            "{\"registros\":[{\"ts\":\"2041-06-14T01:40:00\",\"tipo\":\"corte\",\"afecta\":[\"COM\",\"NOEXISTE\"]}]}"
      map pTipo ps `shouldContain` [Corrupto]
      fmap evTipo (eventoPorId "ene-000001" es) `shouldBe`
        Just (CorteEnergia [COM] Nothing)
      fmap evEstado (eventoPorId "ene-000001" es) `shouldBe`
        Just EstadoSospechoso

    it "procesa el energia.json real" $ do
      bytes <- BS.readFile "../data/entrada/energia.json"
      case decodificarUtf8 bytes of
        Left errorDecodificacion ->
          expectationFailure (T.unpack errorDecodificacion)
        Right contenido -> do
          let (ps, es) = parseEnergia contenido
          length es `shouldBe` 4
          ps `shouldBe` []

  describe "Parser.Radio" $ do
    let tabla = construirIdentidad personasBase
        (problemas, eventos) = parseRadio tabla radioTXT

    it "lee 8 mensajes y registra los alias jefe y Luka" $ do
      length eventos `shouldBe` 8
      map pTipo problemas `shouldMatchList` [AliasUsado, AliasUsado]
      map pEvidencia problemas `shouldMatchList`
        [["rad-000008"], ["rad-000010"]]

    it "une el mensaje partido en dos líneas" $ do
      case eventoPorId "rad-000002" eventos of
        Just e -> case evTipo e of
          MensajeRadio hablante mensaje _ _ -> do
            hablante `shouldBe` "Petrov"
            mensaje `shouldSatisfy` T.isSuffixOf "cena."
          otro -> expectationFailure ("tipo inesperado: " ++ show otro)
        Nothing -> expectationFailure "no se leyó el mensaje de 00:52"

    it "convierte la hora del mensaje a UTC" $
      fmap evHora (eventoPorId "rad-000004" eventos) `shouldBe`
        Just (Exacta (del14 1 27 0))

    it "resuelve jefe como Okafor" $ do
      let encontrado = eventoPorId "rad-000008" eventos
      fmap evPersona encontrado `shouldBe`
        Just (Just (Conocida (PersonaId "okafor")))
      fmap evEstado encontrado `shouldBe` Just EstadoValido

    it "resuelve Luka como Petrov" $
      fmap evPersona (eventoPorId "rad-000010" eventos) `shouldBe`
        Just (Just (Conocida (PersonaId "petrov")))

    it "no pone RAD a todos los hablantes" $ do
      let moduloDe e = campo "modulo" (eventoAJson e)
      fmap moduloDe (eventoPorId "rad-000004" eventos) `shouldBe` Just (Just Null)
      fmap moduloDe (eventoPorId "rad-000005" eventos) `shouldBe`
        Just (Just (String "DOR"))
      fmap moduloDe (eventoPorId "rad-000009" eventos) `shouldBe` Just (Just Null)
      fmap moduloDe (eventoPorId "rad-000002" eventos) `shouldBe`
        Just (Just (String "RAD"))
      fmap moduloDe (eventoPorId "rad-000010" eventos) `shouldBe` Just (Just Null)

    it "menciona a la doctora en LAB-B desde 00:52" $ do
      let menciones = maybe [] mencionesDeEvento (eventoPorId "rad-000002" eventos)
      map (campo "persona_texto") menciones `shouldContain`
        [Just (String "la doctora")]
      map (campo "modulo") menciones `shouldContain`
        [Just (String "LAB-B")]

    it "menciona a Irene en GEN a la 01:30" $ do
      let menciones = maybe [] mencionesDeEvento (eventoPorId "rad-000009" eventos)
      case find ((== Just (String "Irene")) . campo "persona_texto") menciones of
        Just mencion -> do
          campo "modulo" mencion `shouldBe` Just (String "GEN")
          campo "ts_utc" mencion `shouldBe`
            Just (String "2041-06-14T01:30:00Z")
          campo "ts_margen_min" mencion `shouldBe` Just (Number 10)
        Nothing -> expectationFailure "falta la mención de Irene en GEN"

    it "deja doc como hablante ambiguo" $ do
      let (ps, es) = parseRadio tabla "[01:27] doc: revisar a Kimura"
      map pTipo ps `shouldContain` [AliasAmbiguo]
      fmap evEstado (eventoPorId "rad-000001" es) `shouldBe`
        Just EstadoAmbiguo

    it "registra una hora de radio inválida" $ do
      let (ps, es) = parseRadio tabla "[99:99] Petrov: hola"
      map pTipo ps `shouldContain` [HoraFormatoRaro]
      fmap evHora (eventoPorId "rad-000001" es) `shouldBe`
        Just HoraDesconocida
      fmap evEstado (eventoPorId "rad-000001" es) `shouldBe`
        Just EstadoCorrupto

    it "registra un hablante desconocido" $ do
      let (ps, es) = parseRadio tabla "[01:00] Nadie: hola"
      map pTipo ps `shouldContain` [Corrupto]
      fmap evEstado (eventoPorId "rad-000001" es) `shouldBe`
        Just EstadoSospechoso

    it "procesa el radio.txt real" $ do
      bytes <- BS.readFile "../data/entrada/radio.txt"
      case decodificarUtf8 bytes of
        Left errorDecodificacion ->
          expectationFailure (T.unpack errorDecodificacion)
        Right contenido -> do
          let (ps, es) = parseRadio tabla contenido
          length es `shouldBe` 8
          length ps `shouldBe` 2

  describe "Parser.Bitacora" $ do
    let (problemas, eventos) = parseBitacora bitacoraTXT

    it "lee 4 entradas y registra los alias mencionados" $ do
      length eventos `shouldBe` 4
      map pTipo problemas `shouldMatchList`
        [AliasUsado, AliasAmbiguo, AliasUsado]

    it "une la entrada partida en dos líneas" $
      case eventoPorId "bit-000002" eventos of
        Just e -> case evTipo e of
          NotaBitacora texto _ _ ->
            texto `shouldSatisfy` T.isSuffixOf "tormenta."
          otro -> expectationFailure ("tipo inesperado: " ++ show otro)
        Nothing -> expectationFailure "no se leyó la entrada del 12/06"

    it "guarda la fecha del 12/06 como aproximada" $ do
      let encontrado = eventoPorId "bit-000002" eventos
      fmap evHora encontrado `shouldBe`
        Just (Aproximada (del12 12 0 0) 720)
      fmap evEstado encontrado `shouldBe` Just EstadoValido

    it "guarda el dato de la tarjeta perdida de Petrov" $
      case eventoPorId "bit-000002" eventos of
        Just e -> do
          let datos = campo "datos" (eventoAJson e)
          (campo "tarjeta_perdida" =<< datos) `shouldBe`
            Just (String "LP-04")
          (campo "perdida_desde" =<< datos) `shouldBe`
            Just (String "2041-06-12T00:00:00Z")
        Nothing -> expectationFailure "no se leyó la entrada del 12/06"

    it "menciona a Okafor, doc y Kimura en el comedor" $ do
      let menciones = maybe [] mencionesDeEvento (eventoPorId "bit-000006" eventos)
      map (campo "persona_texto") menciones `shouldMatchList`
        [Just (String "Okafor"), Just (String "doc"), Just (String "Kimura")]
      map (campo "modulo") menciones `shouldSatisfy` all (== Just (String "COM"))

    it "no inventa una persona para la nota" $
      fmap evPersona (eventoPorId "bit-000002" eventos) `shouldBe` Just Nothing

    it "resuelve la doctora Valcárcel por el apellido" $ do
      let encontrado = problemaPorTipo AliasUsado problemas
      fmap pEvidencia encontrado `shouldBe` Just ["bit-000004"]

    it "marca el doc como ambiguo" $ do
      let encontrado = problemaPorTipo AliasAmbiguo problemas
      fmap pEvidencia encontrado `shouldBe` Just ["bit-000006"]

    it "deja 01:50 como hora aproximada" $ do
      let encontrado = eventoPorId "bit-000006" eventos
      fmap evHora encontrado `shouldBe`
        Just (Aproximada (del14 1 50 0) 10)

    it "lee 03:00 como hora exacta" $
      fmap evHora (eventoPorId "bit-000008" eventos) `shouldBe`
        Just (Exacta (del14 3 0 0))

    it "registra una fecha inválida" $ do
      let (ps, es) = parseBitacora "32/06 - Día 1. Nota"
      map pTipo ps `shouldContain` [Corrupto]
      fmap evEstado (eventoPorId "bit-000001" es) `shouldBe`
        Just EstadoCorrupto

    it "registra una hora inválida" $ do
      let (ps, es) = parseBitacora "14/06 - Día 6, 99:99. Nota"
      map pTipo ps `shouldContain` [HoraFormatoRaro]
      fmap evHora (eventoPorId "bit-000001" es) `shouldBe`
        Just HoraDesconocida
      fmap evEstado (eventoPorId "bit-000001" es) `shouldBe`
        Just EstadoCorrupto

    it "procesa la bitacora.txt real" $ do
      bytes <- BS.readFile "../data/entrada/bitacora.txt"
      case decodificarUtf8 bytes of
        Left errorDecodificacion ->
          expectationFailure (T.unpack errorDecodificacion)
        Right contenido -> do
          let (ps, es) = parseBitacora contenido
          length es `shouldBe` 4
          length ps `shouldBe` 3

  describe "Validacion" $ do
    let tabla = construirIdentidad personasBase
        (_, evTarjetas) = parseTarjetas tabla tarjetasCSV
        (_, evPresencia) = parsePresencia presenciaCSV
        (_, evTemperatura) = parseTemperatura temperaturaCSV
        (_, evEnergia) = parseEnergia energiaJSON
        (_, evRadio) = parseRadio tabla radioTXT
        (_, evBitacora) = parseBitacora bitacoraTXT
        todos = concat
          [evTarjetas, evPresencia, evTemperatura, evEnergia, evRadio, evBitacora]
        problemas = validar tabla todos

    it "encuentra las tres contradicciones de la noche" $ do
      length problemas `shouldBe` 3
      map pTipo problemas `shouldBe` [Contradiccion, Contradiccion, Contradiccion]
      map pEvidencia problemas `shouldMatchList`
        [ ["ene-000002", "rad-000006", "bit-000006"]
        , ["ene-000003", "rad-000008"]
        , ["ene-000002", "rad-000007"]
        ]

    it "detecta un acceso concedido sin permiso" $ do
      let evento = eventoEjemplo
            { evId = "tarj-999999"
            , evLinea = 99
            , evPersona = Just (Conocida (PersonaId "valcarcel"))
            , evTipo = AccesoTarjeta (Tarjeta "IV-07") (Puerta 8) ALM EXT Concedido
            , evEstado = EstadoValido
            }
          ps = validar tabla [evento]
      length ps `shouldBe` 1
      fmap pEvidencia (listToMaybe ps) `shouldBe` Just ["tarj-999999"]

    it "no marca un acceso permitido" $
      validar tabla [eventoEjemplo] `shouldBe` []

    it "no inventa contradicciones sin evidencia" $
      validar tabla [] `shouldBe` []

  describe "Timeline" $ do
    let tabla = construirIdentidad personasBase
        (_, evTarjetas) = parseTarjetas tabla tarjetasCSV
        (_, evPresencia) = parsePresencia presenciaCSV
        (_, evTemperatura) = parseTemperatura temperaturaCSV
        (_, evEnergia) = parseEnergia energiaJSON
        (_, evRadio) = parseRadio tabla radioTXT
        (_, evBitacora) = parseBitacora bitacoraTXT
        todos = concat
          [evTarjetas, evPresencia, evTemperatura, evEnergia, evRadio, evBitacora]
        timeline = construirTimeline todos
        eventos = tlEventos timeline

    it "conserva 56 eventos y deja fuera el corrupto" $ do
      length eventos `shouldBe` 56
      eventoPorId "tarj-000008" eventos `shouldBe` Nothing

    it "ordena por UTC e incluye las notas de días previos" $ do
      fmap evId (listToMaybe eventos) `shouldBe` Just "bit-000002"
      fmap evId (listToMaybe (reverse eventos)) `shouldBe` Just "bit-000008"

    it "ubica la nota aproximada de 01:50 antes de radio 02:00" $ do
      let ids = map evId eventos
      case (elemIndex "bit-000006" ids, elemIndex "rad-000007" ids) of
        (Just a, Just b) -> a `shouldSatisfy` (< b)
        _ -> expectationFailure "faltan eventos en la línea de tiempo"

    it "marca la ventana del apagón de 01:40 a 02:15" $
      case tlSinDatos timeline of
        [intervalo] -> do
          isDesde intervalo `shouldBe` del14 1 40 0
          isHasta intervalo `shouldBe` del14 2 15 0
        _ -> expectationFailure "se esperaba un solo intervalo sin datos"

    it "agrupa por módulo y por persona" $ do
      M.member ALM (tlPorModulo timeline) `shouldBe` True
      M.member RAD (tlPorModulo timeline) `shouldBe` True
      M.member (PersonaId "valcarcel") (tlPorPersona timeline) `shouldBe` True
      M.member (PersonaId "petrov") (tlPorPersona timeline) `shouldBe` True

    it "serializa eventos, intervalos y agrupaciones" $ do
      let json = timelineAJson timeline
      case campo "eventos" json of
        Just (Array xs) -> length (toList xs) `shouldBe` 56
        otro -> expectationFailure ("eventos inesperado: " ++ show otro)
      case campo "sin_datos" json of
        Just (Array xs) -> length (toList xs) `shouldBe` 1
        otro -> expectationFailure ("sin_datos inesperado: " ++ show otro)
      (campo "ALM" =<< campo "por_modulo" json) `shouldSatisfy` isJust
      (campo "valcarcel" =<< campo "por_persona" json) `shouldSatisfy` isJust

  describe "Integrador" $ do
    let entradas = Entradas
          { eTarjetas = tarjetasCSV
          , eRadio = radioTXT
          , eEnergia = energiaJSON
          , ePresencia = presenciaCSV
          , eTemperatura = temperaturaCSV
          , eBitacora = bitacoraTXT
          , ePersonal = personalCSV
          , eEstacion = estacionCSV
          }
        resultado = procesar entradas

    it "procesa los ocho archivos" $ do
      length (rEventos resultado) `shouldBe` 57
      length (rProblemas resultado) `shouldBe` 13
      length (tlEventos (rTimeline resultado)) `shouldBe` 56

    it "junta problemas de parsers y contradicciones" $ do
      let tipos = map pTipo (rProblemas resultado)
      length (filter (== Contradiccion) tipos) `shouldBe` 3
      tipos `shouldSatisfy` \ts ->
        all (`elem` ts)
          [ Duplicado, Corrupto, TarjetaSospechosa, SeparadorDistinto
          , ModuloNombreAlterno, AliasUsado, AliasAmbiguo
          ]

    it "arma el lote que espera Java" $ do
      let lote = loteAJson (rEventos resultado) (rProblemas resultado)
      case campo "eventos" lote of
        Just (Array xs) -> length (toList xs) `shouldBe` 57
        otro -> expectationFailure ("eventos inesperado: " ++ show otro)
      case campo "problemas" lote of
        Just (Array xs) -> length (toList xs) `shouldBe` 13
        otro -> expectationFailure ("problemas inesperado: " ++ show otro)

  describe "Json" $ do
    it "serializa un evento con los campos que lee Java" $ do
      let v = eventoAJson eventoEjemplo
      campo "id" v `shouldBe` Just (String "tarj-000005")
      campo "fuente" v `shouldBe` Just (String "tarjetas")
      campo "origen" v `shouldBe` Just (String "archivo")
      campo "linea" v `shouldBe` Just (Number 5)
      campo "tipo" v `shouldBe` Just (String "acceso_tarjeta")
      campo "persona_texto" v `shouldBe` Just (String "IV-07")
      campo "persona_id" v `shouldBe` Just (String "valcarcel")
      campo "tarjeta" v `shouldBe` Just (String "IV-07")
      campo "modulo" v `shouldBe` Just (String "GEN")
      campo "puerta" v `shouldBe` Just (String "P4")
      campo "ts_utc" v `shouldBe` Just (String "2041-06-14T01:20:33Z")
      campo "ts_precision" v `shouldBe` Just (String "exacta")
      campo "ts_margen_min" v `shouldBe` Just (Number 0)
      campo "estado" v `shouldBe` Just (String "valido")

    it "serializa los datos propios de un acceso" $ do
      let datos = campo "datos" (eventoAJson eventoEjemplo)
      (campo "desde" =<< datos) `shouldBe` Just (String "LAB-B")
      (campo "hacia" =<< datos) `shouldBe` Just (String "GEN")
      (campo "resultado" =<< datos) `shouldBe` Just (String "OK")

    it "serializa una hora desconocida como null" $ do
      let v = eventoAJson eventoEjemplo
            { evHora = HoraDesconocida
            , evHoraOriginal = "12/06"
            }
      campo "ts_utc" v `shouldBe` Just Null
      campo "ts_precision" v `shouldBe` Just (String "desconocida")
      campo "ts_margen_min" v `shouldBe` Just (Number 0)

    it "serializa una hora aproximada con su margen" $ do
      let v = eventoAJson eventoEjemplo
            { evHora = Aproximada (del14 1 50 0) 10
            , evHoraOriginal = "01:50 aprox."
            }
      campo "ts_utc" v `shouldBe` Just (String "2041-06-14T01:50:00Z")
      campo "ts_precision" v `shouldBe` Just (String "aproximada")
      campo "ts_margen_min" v `shouldBe` Just (Number 10)

    it "serializa un consumo eléctrico como objeto por módulo" $ do
      let v = datosEvento (ConsumoElectrico [(COM, 2.1), (RAD, 1.1)])
      campo "COM" v `shouldBe` Just (Number 2.1)
      campo "RAD" v `shouldBe` Just (Number 1.1)

    it "serializa un problema con su evidencia" $ do
      let v = problemaAJson problemaEjemplo
      campo "id" v `shouldBe` Just (String "prob-tarjetas-006")
      campo "tipo" v `shouldBe` Just (String "duplicado")
      campo "severidad" v `shouldBe` Just (String "media")
      campo "evidencia" v `shouldBe` Just (toJSON (["tarj-000005"] :: [Text]))

    it "arma el lote eventos/problemas de POST /evidencia" $ do
      let v = loteAJson [eventoEjemplo] [problemaEjemplo]
      campo "eventos" v `shouldBe` Just (toJSON [eventoAJson eventoEjemplo])
      campo "problemas" v `shouldBe` Just (toJSON [problemaAJson problemaEjemplo])

  describe "auxiliares de prueba" $
    it "encuentra una persona por id" $
      isJust (find ((== PersonaId "valcarcel") . piId) personasBase) `shouldBe` True
