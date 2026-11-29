:- encoding(utf8).
/*  ===================================================================
    Halley-7 · tests.plt — pruebas del razonador Prolog
    Ejecutar desde la raíz del repositorio:
        swipl -g run_tests -t halt prolog/tests.plt
    =================================================================== */

:- use_module(library(plunit)).
:- use_module(library(csv)).
:- use_module(library(lists)).
:- use_module(library(http/json)).

%  Carpeta de este archivo, para cargar los módulos y los CSV con
%  rutas que funcionen desde cualquier carpeta.
:- prolog_load_context(directory, Dir),
   asserta(user:dir_tests(Dir)).

:- dir_tests(D), atom_concat(D, '/estacion.pl', F), use_module(F).
:- dir_tests(D), atom_concat(D, '/evidencia.pl', F), use_module(F).

%  Snapshot de ejemplo (evidencia_ejemplo.json) para las pruebas.
snap_ejemplo(S) :-
    dir_tests(D), atom_concat(D, '/evidencia_ejemplo.json', F),
    cargar_snapshot(archivo(F), S).

ruta_entrada(Archivo, Ruta) :-
    dir_tests(D),
    atomic_list_concat([D, '/../data/entrada/', Archivo], Ruta).

/* -------------------------------------------------------------------
   Parte 1: estacion.pl
   ------------------------------------------------------------------- */
:- begin_tests(estacion).

test(ocho_modulos) :-
    aggregate_all(count, modulo(_, _), 8).

test(grafo_no_dirigido, [nondet]) :-
    conectado('GEN', 'LAB-B', 'P4'),
    conectado('LAB-B', 'GEN', 'P4').

test(anillo_de_seis) :-
    % Los 6 módulos del anillo tienen exactamente 2 vecinos dentro del anillo.
    Anillo = ['COM','DOR','LAB-A','LAB-B','GEN','RAD'],
    forall(member(M, Anillo),
           ( findall(V, (conectado(M, V, _), memberchk(V, Anillo)), Vs),
             length(Vs, 2) )).

test(valcarcel_sin_p7_ni_p8) :-
    \+ persona_abre(valcarcel, 'P7'),
    \+ persona_abre(valcarcel, 'P8'),
    persona_abre(valcarcel, 'P4').

test(puertas_sin_lector_las_abre_cualquiera, [nondet]) :-
    persona_abre(kimura, 'P1'),
    persona_abre(kimura, 'P6').

test(alias_conocido) :-
    resolver_persona("Luka", [petrov]).

test(alias_ambiguo) :-
    resolver_persona("doc", [valcarcel, vidal]).

test(apellido_directo) :-
    resolver_persona('Valcarcel', [valcarcel]).

test(desconocido) :-
    resolver_persona("Fulano", []).

%  Los hechos coinciden con estacion.csv (no hay errores de copia).
test(puertas_igual_que_csv) :-
    ruta_entrada('estacion.csv', R),
    csv_read_file(R, [_Cabecera|Filas], [functor(fila), convert(false), encoding(utf8)]),
    length(Filas, 8),
    forall(member(fila(P, M1, M2, L), Filas),
           ( atom_string(PA, P), atom_string(A1, M1), atom_string(A2, M2),
             atom_string(LA, L),
             puerta(PA, A1, A2, LA) )).

%  Los accesos coinciden con personal.csv.
test(accesos_igual_que_csv) :-
    ruta_entrada('personal.csv', R),
    csv_read_file(R, [_Cabecera|Filas], [functor(fila), convert(false), encoding(utf8)]),
    forall(member(fila(T, _, _, Accesos), Filas),
           ( atom_string(TA, T),
             split_string(Accesos, " ", " ", Ps0),
             exclude(==(""), Ps0, Ps),
             maplist([PS, PA]>>atom_string(PA, PS), Ps, PAs),
             msort(PAs, Esperados),
             findall(X, acceso(TA, X), Xs), msort(Xs, Esperados) )).

:- end_tests(estacion).

/* -------------------------------------------------------------------
   Parte 2: evidencia.pl
   ------------------------------------------------------------------- */
:- begin_tests(evidencia).

test(hora_dos_puntos) :- hora_a_seg("01:50", 6600).
test(hora_con_punto)  :- hora_a_seg("01.30", 5400).       % formato de presencia
test(hora_segundos)   :- hora_a_seg("01:39:47", 5987).
test(hora_iso)        :- hora_a_seg("2041-06-14T01:20:33Z", 4833).
test(hora_invalida, [fail]) :- hora_a_seg("25.99", _).
test(seg_a_hora)      :- seg_a_hora(5987, '01:39:47').

%  El epoch de temperatura 2254786200 es la 01:30 UTC (calculado por Haskell).
test(epoch_temperatura) :-
    snap_ejemplo(S),
    evento(S, ev('temp-000002', temperatura, _, _, _, t(5400, 0), _, _)), !.

test(carga_con_version) :-
    snap_ejemplo(S),
    snapshot_version(S, 0),
    S = snapshot(_, Evs), length(Evs, N), N > 50.

test(acceso_tarjeta) :-
    snap_ejemplo(S),
    evento(S, ev('tarj-000005', tarjetas, acceso_tarjeta, tarjeta('IV-07'),
                 acceso('P4', 'LAB-B', 'GEN', ok), t(4833, 0), valido, _)), !.

test(denegado) :-
    snap_ejemplo(S),
    evento(S, ev('tarj-000013', _, _, tarjeta('DV-02'),
                 acceso('P4', _, _, denegado), _, _, _)), !.

%  Los problemáticos SE CONSERVAN, pero no son usables como prueba.
test(duplicado_se_conserva_pero_no_se_usa) :-
    snap_ejemplo(S),
    evento(S, E), E = ev('tarj-000006', _, _, _, _, _, duplicado, _), !,
    \+ usable(E).

test(corrupto_se_conserva) :-
    snap_ejemplo(S),
    evento(S, E), E = ev('tarj-000008', _, _, tarjeta(desconocida), _, desconocida, corrupto, _), !,
    \+ usable(E).

test(sospechoso_si_es_usable) :-
    snap_ejemplo(S),
    evento(S, E), E = ev('tarj-000009', _, _, _, _, _, sospechoso, _), !,
    usable(E).

%  Una línea de radio produce el evento principal y la mención ambigua.
test(mencion_ambigua_mismo_id) :-
    snap_ejemplo(S),
    evento(S, ev('radio-000002', radio, _, persona(petrov), en('RAD'), t(3120, 0), _, _)), !,
    evento(S, ev('radio-000002', radio, _, ambigua([valcarcel, vidal]), en('LAB-B'), _, _, _)), !.

%  La mención de Ruiz trae su propia hora aproximada (01:30 +- 5 min).
test(mencion_con_hora_propia) :-
    snap_ejemplo(S),
    evento(S, ev('radio-000009', _, _, persona(valcarcel), en('GEN'), t(5400, 300), _, _)), !.

test(hora_aproximada_bitacora) :-
    snap_ejemplo(S),
    evento(S, ev('bita-000006', _, _, persona(okafor), en('COM'), t(6600, 600), _, _)), !.

test(tarjeta_perdida_en_datos) :-
    snap_ejemplo(S),
    evento(S, ev('bita-000002', _, _, _, _, desconocida, _, Datos)), !,
    memberchk(tarjeta_perdida-'LP-04', Datos),
    memberchk(perdida_desde-Desde, Datos), Desde < 0.

test(corte_energia) :-
    snap_ejemplo(S),
    evento(S, ev('ener-000002', energia, corte_energia, _, corte(Ms), t(6000, 0), _, _)), !,
    \+ memberchk('RAD', Ms).

test(conteo_presencia) :-
    snap_ejemplo(S),
    evento(S, ev('pres-000004', presencia, _, _, conteo('LAB-A', 0), t(5400, 0), _, _)), !.

%  Lo mismo desde una lista JSON (como llegará en POST /preguntar).
test(desde_lista_json) :-
    atom_json_dict('[{"id":"x-1","fuente":"vivo","tipo":"lectura_temperatura","modulo":"ALM","ts_utc":"2041-06-14T03:00:00Z","estado":"valido"}]', L, []),
    json_a_snapshot(L, snapshot(0, [ev('x-1', vivo, lectura_temperatura, nadie, en('ALM'), t(10800, 0), valido, [])])).

:- end_tests(evidencia).
