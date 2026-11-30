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
