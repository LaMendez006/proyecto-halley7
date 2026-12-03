# Declaración de uso de inteligencia artificial — Halley-7

El enunciado permite usar IA para consultar dudas siempre que se declare. Cada integrante declara aquí su propio uso.

## Integrante 3 (Prolog C2, Julia C3)

- **Herramienta:** Claude (Anthropic).
- **Para qué se usó:**
  - planear el trabajo por fases;
  - proponer y redactar código de Prolog (`estacion.pl`, `evidencia.pl`, `reglas.pl`, `servidor.pl`) y de Julia (`Lecturas.jl`, `Cola.jl`, `Anomalias.jl`, `Reenvio.jl`, `Receptor.jl`, `Simulador.jl`), con sus pruebas;
  - revisar la compatibilidad con el código de Java;
  - redactar la documentación (`no_se_puede_saber.md`, entradas de esta bitácora).
- **Cómo se verificó lo generado:**
  - todo el código se ejecutó en el equipo de la integrante: `swipl -g run_tests -t halt prolog/tests.plt` (61 pruebas) y `julia --project=julia julia/test/runtests.jl` (128 pruebas);
  - se probó a mano con `curl` (receptor, simulador, pausa y reanudación);
  - el Integrante 2 corrió las pruebas de integración A, B y C contra Java y PostgreSQL, y los conteos coincidieron exactamente.
- **Decisiones propias del equipo:**
  - la asignación de capacidades a lenguajes;
  - los acuerdos de contrato con Java (formato de evidencia, manejo de tarjetas desconocidas);
  - la revisión de cada Pull Request.

  Las justificaciones de cada decisión están en `docs/BITACORA.md`, y la integrante debe poder explicarlas sin ayuda en la sustentación.

## Integrante 1 (Haskell C1, Julia C6)

- **Herramienta:** OpenCode (asistente de IA; modelo DeepSeek V4.1 Flash).
- **Para qué se usó:**
  - planear el trabajo por fases y separar las ramas de Git;
  - proponer y redactar el código de Haskell (`Tipos`, `Hora`, `Persona`, `Referencia`, los seis parsers, `Validacion`, `Timeline`, `Json`, `Integrador` y `Main`), con sus pruebas;
  - proponer y redactar el informe de Julia (`Informe.jl`, `generar_informe.jl`, `test_informe.jl`);
  - revisar el contrato con Java y la documentación (`BITACORA.md`, `USO_IA.md`, `README.md`).
- **Cómo se verificó lo generado:**
  - todo el código se compiló con `cabal build all`;
  - Haskell: `109` pruebas con `cabal exec ghci -- -isrc test/Spec.hs -e main`, porque Smart App Control bloquea el ejecutable de pruebas;
  - Julia: `168` pruebas con `julia --compiled-modules=no --project=julia julia/test/runtests.jl`, por el mismo bloqueo de binarios;
  - se ejecutó el flujo real de Haskell sobre los ocho archivos: `57` eventos, `13` problemas y `56` eventos en la línea de tiempo;
  - se generó `informe/informe.html` desde la salida local y se revisó que tuviera las cinco secciones.
- **Decisiones propias del equipo:**
  - la asignación de C1 a Haskell y C6 a Julia;
  - la identidad ambigua de `doc`/`la doctora` y el tratamiento de LP-04 como sospechosa;
  - conservar duplicados y corruptos en vez de borrarlos;
  - la ventana sin datos de 01:40 a 02:15;
  - las secciones y el formato del informe.

  Las justificaciones están en `docs/BITACORA.md`. El Integrante 1 debe poder explicar el código y las decisiones sin ayuda en la sustentación; la IA se usó como apoyo, no para delegar el criterio.

## Integrante 2 (Java C4 y C5, PostgreSQL)

- **Herramienta:** Claude (Anthropic), en conversaciones de chat.
- **Para qué se usó:**
  - diseñar el modelo de datos, los triggers solo-anexo, la cadena de hashes y los snapshots;
  - proponer y redactar el código de Java (servidor HTTP, almacén, custodia, cliente de Prolog, consultas, correcciones, vigilante de alertas y página web) y sus pruebas JUnit;
  - redactar `scripts/setup_db.sh`, `verificar_cadena.sh`, `demo_manipulacion.sh`, `prueba_concurrencia.sh`, `prueba_robustez.sh` y `generar_informe.sh`;
  - resolver problemas de entorno en Windows (codificación de `psql`, saltos de línea CRLF, bloqueos de OneDrive en `target/` y `dist-newstyle/`);
  - revisar la integración con Haskell, Prolog y Julia, y redactar la documentación (`formato_hash.md`, las entradas de esta bitácora, `pruebas_robustez.md`, el informe escrito).
- **Cierre del proyecto (1 de diciembre):** también con Claude se agregaron `GET /consultas`, la reconstrucción por HTTP, el guion de tarjetas y presencia del simulador, el endurecimiento de `run.sh` y los scripts de robustez. Esos cambios se probaron en un entorno aparte (Linux, PostgreSQL 16, GHC 9.4, Julia 1.9, SWI-Prolog 9) y deben revisarlos y explicarlos los responsables de cada componente antes de la sustentación.
- **Cómo se verificó lo generado:**
  - cada commit se compiló y se probó en el equipo del integrante: `mvn package` (74 pruebas) y `HALLEY_TEST_DB=1 mvn package` contra `halley7_test` (91 pruebas);
  - pruebas en vivo con `curl` y en el navegador: carga de los 8 archivos, preguntas a Prolog, correcciones, alertas, verificación y demo de manipulación;
  - pruebas de integración A, B y C con Julia y Prolog (conteos exactos: 390 lecturas emitidas = 390 en la base = 390 eslabones);
  - pruebas de robustez documentadas en `docs/pruebas_robustez.md`.
- **Decisiones propias del equipo:**
  - la asignación de C4 y C5 a Java, y PostgreSQL nativo en vez de Docker;
  - los acuerdos de contrato con Haskell, Prolog y Julia (formato del lote, tarjetas desconocidas como sospechosas, códigos 200/400/503);
  - la revisión de cada Pull Request.

  Las justificaciones están en `docs/BITACORA.md`. El Integrante 2 debe poder explicar el código y las decisiones sin ayuda en la sustentación; la IA se usó como apoyo, no para delegar el criterio.
