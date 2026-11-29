:- encoding(utf8).
/*  ===================================================================
    Halley-7 · tests.plt — pruebas del razonador Prolog
    Ejecutar desde la raíz del repositorio:
        swipl -g run_tests -t halt prolog/tests.plt
    =================================================================== */

:- use_module(library(plunit)).
:- use_module(library(csv)).
:- use_module(library(lists)).

%  Carpeta de este archivo, para cargar los módulos y los CSV con
%  rutas que funcionen desde cualquier carpeta.
:- prolog_load_context(directory, Dir),
   asserta(user:dir_tests(Dir)).

:- dir_tests(D), atom_concat(D, '/estacion.pl', F), use_module(F).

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
