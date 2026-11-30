{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE ScopedTypeVariables #-}

module Main (main) where

import Control.Concurrent (threadDelay)
import Control.Exception (SomeException, try)
import Control.Monad (filterM, unless, when)
import Data.Aeson (Value)
import qualified Data.Aeson as A
import qualified Data.ByteString as BS
import qualified Data.ByteString.Lazy.Char8 as BL
import Data.List (dropWhileEnd, isPrefixOf)
import Data.Text (Text)
import qualified Data.Text as T
import Network.HTTP.Client
  ( Manager, RequestBody (RequestBodyLBS), defaultManagerSettings
  , httpLbs, method, newManager, parseRequest, requestBody, requestHeaders
  , responseBody, responseStatus
  )
import Network.HTTP.Types.Header (hContentType)
import Network.HTTP.Types.Method (methodPost)
import Network.HTTP.Types.Status (statusCode)
import System.Directory
  ( createDirectoryIfMissing, doesDirectoryExist, doesFileExist )
import System.Environment (getArgs)
import System.Exit (exitFailure, exitSuccess)
import System.FilePath ((</>), normalise, takeDirectory, takeFileName)
import System.IO (hPutStrLn, stderr)

import Codificacion (decodificarUtf8)
import Integrador (Entradas (..), Resultado (..), procesar)
import Json (loteAJson, problemasAJson)
import Timeline (timelineAJson)

data Opciones = Opciones
  { oEntrada :: Maybe FilePath
  , oSalida  :: Maybe FilePath
  , oEnviar  :: Bool
  , oJava    :: String
  , oAyuda   :: Bool
  } deriving (Eq, Show)

opcionesPorDefecto :: Opciones
opcionesPorDefecto =
  Opciones
    { oEntrada = Nothing
    , oSalida = Nothing
    , oEnviar = False
    , oJava = "http://127.0.0.1:8080"
    , oAyuda = False
    }

parseOpciones :: [String] -> Either String Opciones
parseOpciones = go opcionesPorDefecto
  where
    go opciones [] = Right opciones
    go opciones ("--entrada" : ruta : resto)
      | "-" `isPrefixOf` ruta = Left "falta el valor de --entrada"
      | otherwise = go opciones { oEntrada = Just ruta } resto
    go _ ["--entrada"] = Left "falta el valor de --entrada"
    go opciones ("--salida" : ruta : resto)
      | "-" `isPrefixOf` ruta = Left "falta el valor de --salida"
      | otherwise = go opciones { oSalida = Just ruta } resto
    go _ ["--salida"] = Left "falta el valor de --salida"
    go opciones ("--java" : url : resto)
      | "-" `isPrefixOf` url = Left "falta el valor de --java"
      | otherwise = go opciones { oJava = url } resto
    go _ ["--java"] = Left "falta el valor de --java"
    go opciones ("--enviar" : resto) =
      go opciones { oEnviar = True } resto
    go opciones ("--ayuda" : resto) =
      go opciones { oAyuda = True } resto
    go opciones ("-h" : resto) =
      go opciones { oAyuda = True } resto
    go opciones (opcion : resto)
      | "-" `isPrefixOf` opcion = Left ("opción desconocida: " ++ opcion)
      | otherwise = go opciones { oEntrada = Just opcion } resto

main :: IO ()
main = do
  argumentos <- getArgs
  case parseOpciones argumentos of
    Left errorOpciones -> do
      hPutStrLn stderr errorOpciones
      printUsage
      exitFailure
    Right opciones
      | oAyuda opciones -> do
          printUsage
          exitSuccess
      | otherwise -> ejecutar opciones

ejecutar :: Opciones -> IO ()
ejecutar opciones = do
  rutaEntrada <- resolverEntrada (oEntrada opciones)
  entradas <- leerEntradas rutaEntrada
  case entradas of
    Left errorLectura -> do
      hPutStrLn stderr ("No se pudieron leer las entradas: " ++ T.unpack errorLectura)
      exitFailure
    Right contenido -> do
      let resultado = procesar contenido
          rutaSalida = resolverSalida (oSalida opciones) rutaEntrada
          rutaTimeline = rutaSalida </> "timeline.json"
          rutaProblemas = rutaSalida </> "problemas.json"

      createDirectoryIfMissing True rutaSalida
      BL.writeFile rutaTimeline (A.encode (timelineAJson (rTimeline resultado)))
      BL.writeFile rutaProblemas (A.encode (problemasAJson (rProblemas resultado)))

      putStrLn ("Eventos: " ++ show (length (rEventos resultado)))
      putStrLn ("Problemas: " ++ show (length (rProblemas resultado)))
      putStrLn ("Línea de tiempo: " ++ rutaTimeline)
      putStrLn ("Problemas: " ++ rutaProblemas)

      when (oEnviar opciones) $ do
        manager <- newManager defaultManagerSettings
        enviado <- enviar manager (urlEvidencia (oJava opciones))
          (loteAJson (rEventos resultado) (rProblemas resultado))
        unless enviado exitFailure

resolverEntrada :: Maybe FilePath -> IO FilePath
resolverEntrada (Just ruta) = pure ruta
resolverEntrada Nothing = do
  existentes <- filterM doesDirectoryExist ["data/entrada", "../data/entrada"]
  pure $ case existentes of
    (ruta : _) -> ruta
    []         -> "data/entrada"

resolverSalida :: Maybe FilePath -> FilePath -> FilePath
resolverSalida (Just ruta) _ = ruta
resolverSalida Nothing entrada =
  let padre = takeDirectory entrada
  in if takeFileName padre == "data"
       then normalise (takeDirectory padre </> "salida")
       else "salida"

leerEntradas :: FilePath -> IO (Either Text Entradas)
leerEntradas directorio = do
  tarjetas <- leer "tarjetas.csv"
  radio <- leer "radio.txt"
  energia <- leer "energia.json"
  presencia <- leer "presencia.csv"
  temperatura <- leer "temperatura.csv"
  bitacora <- leer "bitacora.txt"
  personal <- leer "personal.csv"
  estacion <- leer "estacion.csv"
  pure $
    Entradas
      <$> tarjetas
      <*> radio
      <*> energia
      <*> presencia
      <*> temperatura
      <*> bitacora
      <*> personal
      <*> estacion
  where
    leer nombre = do
      let ruta = directorio </> nombre
      existe <- doesFileExist ruta
      if not existe
        then pure (Left ("no existe el archivo: " <> T.pack ruta))
        else do
          bytes <- BS.readFile ruta
          pure (decodificarUtf8 bytes)

enviar :: Manager -> String -> Value -> IO Bool
enviar manager url cuerpo = intento (1 :: Int)
  where
    intento n = do
      resultado <- try (post)
      case resultado of
        Right respuesta ->
          let codigo = statusCode (responseStatus respuesta)
              cuerpoRespuesta = BL.unpack (responseBody respuesta)
          in if codigo >= 200 && codigo < 300
               then do
                 putStrLn ("Java respondió: " ++ cuerpoRespuesta)
                 pure True
               else fallo n ("HTTP " ++ show codigo ++ ": " ++ cuerpoRespuesta)
        Left (errorRed :: SomeException) ->
          fallo n (show errorRed)

    fallo n motivo
      | n >= 3 = do
          putStrLn ("No se pudo enviar a Java: " ++ motivo)
          pure False
      | otherwise = do
          putStrLn ("Reintento " ++ show n ++ " de 3: " ++ motivo)
          threadDelay (1000000 * 2 ^ (n - 1))
          intento (n + 1)

    post = do
      base <- parseRequest url
      let peticion = base
            { method = methodPost
            , requestHeaders = [(hContentType, "application/json")]
            , requestBody = RequestBodyLBS (A.encode cuerpo)
            }
      httpLbs peticion manager

urlEvidencia :: String -> String
urlEvidencia base = dropWhileEnd (== '/') base ++ "/evidencia"

printUsage :: IO ()
printUsage =
  putStrLn $ unlines
    [ "Uso: halley-integrador [RUTA_ENTRADA] [opciones]"
    , ""
    , "  RUTA_ENTRADA       carpeta con los ocho archivos (por defecto ../data/entrada)"
    , "  --entrada DIR      igual que RUTA_ENTRADA"
    , "  --salida DIR       carpeta de salida (por defecto ../salida)"
    , "  --enviar           envía el lote a Java con POST /evidencia"
    , "  --java URL         URL base de Java (por defecto http://127.0.0.1:8080)"
    , "  --ayuda, -h        muestra esta ayuda"
    ]
