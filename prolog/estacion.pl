:- encoding(utf8).
/*  ===================================================================
    Halley-7 · estacion.pl
    Responsable: Integrante 3 (Prolog, capacidad C2)

    La estación como HECHOS: módulos, puertas (el grafo), personas,
    tarjetas, accesos y alias. Es información de REFERENCIA (no cambia
    durante la investigación); la evidencia de la noche se maneja aparte,
    en evidencia.pl, y nunca se mezcla con estos hechos.

    Convenciones (las mismas de la BD, db/semillas.sql):
      - Módulos, puertas y tarjetas: el código oficial como átomo
        entre comillas: 'LAB-A', 'P4', 'IV-07'.
      - Personas: apellido en minúsculas y sin tildes: valcarcel.
      - Tiempos: SEGUNDOS desde las 00:00 UTC del 14/06/2041.

    Fuentes: personal.csv, estacion.csv y la sección 2 del enunciado.
    tests.plt comprueba que estos hechos coinciden con los CSV.
    =================================================================== */

:- module(estacion, [
       modulo/2,              % ?Id, ?Nombre
       puerta/4,              % ?Puerta, ?Modulo1, ?Modulo2, ?Lector (si/no)
       palanca_sin_registro/1,% ?Puerta
       persona/3,             % ?Id, ?Nombre, ?Cargo
       tarjeta/2,             % ?Codigo, ?Persona
       acceso/2,              % ?Codigo, ?Puerta
       alias/2,               % ?Texto, ?Persona
       tiempo_pasillo/1,      % -Segundos
       conectado/3,           % ?ModuloA, ?ModuloB, ?Puerta
       tiene_lector/1,        % ?Puerta
       tarjeta_abre/2,        % ?Codigo, ?Puerta
       persona_abre/2,        % ?Persona, ?Puerta
       resolver_persona/2     % +Texto, -Candidatos
   ]).

/* -------------------------------------------------------------------
   Módulos (sección 2 del enunciado). EXT es la plataforma de hielo.
   ------------------------------------------------------------------- */
modulo('COM',   'Comedor').
modulo('DOR',   'Dormitorios').
modulo('LAB-A', 'Laboratorio A').
modulo('LAB-B', 'Laboratorio B').
modulo('GEN',   'Generadores').
modulo('RAD',   'Sala de radio').
modulo('ALM',   'Almacén').
modulo('EXT',   'Exterior').

/* -------------------------------------------------------------------
   Puertas = aristas del grafo (estacion.csv).
   puerta(Puerta, Modulo1, Modulo2, Lector).
   Se declaran UNA sola vez, en el orden del archivo; el sentido
   contrario lo da conectado/3. El anillo es
   COM - DOR - LAB-A - LAB-B - GEN - RAD - COM, y GEN - ALM - EXT.
   ------------------------------------------------------------------- */
puerta('P1', 'COM',   'DOR',   no).
puerta('P2', 'DOR',   'LAB-A', si).
puerta('P3', 'LAB-A', 'LAB-B', si).
puerta('P4', 'LAB-B', 'GEN',   si).
puerta('P5', 'GEN',   'RAD',   si).
puerta('P6', 'RAD',   'COM',   no).
puerta('P7', 'GEN',   'ALM',   si).
puerta('P8', 'ALM',   'EXT',   si).

%  P8 tiene palanca de emergencia: abre sin tarjeta y SIN dejar registro.
%  Por eso que no haya registro en P8 NO prueba que nadie salió
%  (ausencia de evidencia no es evidencia de ausencia).
palanca_sin_registro('P8').

/* -------------------------------------------------------------------
   Personas, tarjetas y accesos (personal.csv).
   ------------------------------------------------------------------- */
persona(okafor,    'Tomás Okafor',    'Jefe de estación').
persona(vidal,     'Daniel Vidal',    'Médico').
persona(ruiz,      'Marta Ruiz',      'Ingeniera eléctrica').
persona(petrov,    'Lucas Petrov',    'Radiooperador').
persona(kimura,    'Aiko Kimura',     'Bióloga').
persona(valcarcel, 'Irene Valcárcel', 'Glacióloga').

tarjeta('JS-01', okafor).
tarjeta('DV-02', vidal).
tarjeta('MR-03', ruiz).
tarjeta('LP-04', petrov).
tarjeta('AK-05', kimura).
tarjeta('IV-07', valcarcel).

%  acceso(Tarjeta, Puerta): la columna "accesos" de personal.csv.
%  OJO: el acceso es de la TARJETA, no de la persona. Quien tenga la
%  tarjeta en la mano abre esas puertas (clave para LP-04, que Petrov
%  reportó perdida). Que la tarjeta esté perdida NO va aquí: es
%  evidencia (bitácora 12/06), no referencia.
acceso('JS-01', 'P2'). acceso('JS-01', 'P3'). acceso('JS-01', 'P4').
acceso('JS-01', 'P5'). acceso('JS-01', 'P7'). acceso('JS-01', 'P8').
acceso('DV-02', 'P2'). acceso('DV-02', 'P3').
acceso('MR-03', 'P2'). acceso('MR-03', 'P4'). acceso('MR-03', 'P5').
acceso('MR-03', 'P7').
acceso('LP-04', 'P2'). acceso('LP-04', 'P5'). acceso('LP-04', 'P7').
acceso('AK-05', 'P2'). acceso('AK-05', 'P3').
acceso('IV-07', 'P2'). acceso('IV-07', 'P3'). acceso('IV-07', 'P4').

/* -------------------------------------------------------------------
   Alias: cómo nombran las fuentes a las personas (igual que la tabla
   alias de la BD). "doc" y "la doctora" tienen DOS candidatos a
   propósito: son ambiguos y el sistema responde con ambas opciones.
   ------------------------------------------------------------------- */
alias(jefe,         okafor).
alias(luka,         petrov).
alias(irene,        valcarcel).
alias('marta ruiz', ruiz).
alias(doc,          vidal).
alias(doc,          valcarcel).
alias('la doctora', vidal).
alias('la doctora', valcarcel).

/* -------------------------------------------------------------------
   Reglas básicas sobre el grafo
   ------------------------------------------------------------------- */

%  Recorrer un pasillo toma 2 minutos con el equipo de invierno.
tiempo_pasillo(120).

%  conectado(A, B, Puerta): el grafo es NO dirigido; una puerta se
%  cruza en ambos sentidos. Con backtracking da los dos sentidos.
conectado(A, B, P) :- puerta(P, A, B, _).
conectado(A, B, P) :- puerta(P, B, A, _).

tiene_lector(P) :- puerta(P, _, _, si).

%  Una tarjeta abre una puerta si la puerta no tiene lector o si la
%  tarjeta tiene ese acceso.
tarjeta_abre(_, P) :- puerta(P, _, _, no).
tarjeta_abre(T, P) :- tiene_lector(P), acceso(T, P).

%  Una persona abre una puerta con SU tarjeta (lo normal, con energía).
%  Los casos especiales (apagón, palanca de P8, tarjeta ajena) se
%  deciden en reglas.pl, porque dependen de la hora y de la evidencia.
persona_abre(Persona, P) :-
    tarjeta(T, Persona),
    tarjeta_abre(T, P).

/* -------------------------------------------------------------------
   resolver_persona(+Texto, -Candidatos)
   Convierte cómo aparece una persona ("Luka", "doc", "valcarcel") en
   la lista de identidades posibles. Nunca elige al azar:
     - [P]      identidad conocida
     - [P1,P2]  alias ambiguo (se responde con ambas)
     - []       no se reconoce (también es una respuesta honesta)
   ------------------------------------------------------------------- */
resolver_persona(Texto, Candidatos) :-
    normalizar(Texto, T),
    candidatos(T, Candidatos0),
    (   Candidatos0 == [], sin_articulo(T, T2)      % "el doc" -> "doc"
    ->  candidatos(T2, Candidatos)
    ;   Candidatos = Candidatos0
    ).

candidatos(T, Candidatos) :-
    (   persona(T, _, _)
    ->  Candidatos = [T]
    ;   findall(P, alias(T, P), Ps),
        sort(Ps, Candidatos)
    ).

sin_articulo(T, T2) :-
    member(Art, ['el ', 'la ']),
    atom_concat(Art, T2, T), !.

%  Minúsculas y sin espacios sobrantes; acepta átomo o string.
normalizar(Texto, Atomo) :-
    text_to_string(Texto, S0),
    string_lower(S0, S1),
    normalize_space(atom(Atomo), S1).
