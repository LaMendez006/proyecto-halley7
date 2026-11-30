:- encoding(utf8).
/*  ===================================================================
    Halley-7 · evidencia.pl
    Responsable: Integrante 3 (Prolog, capacidad C2)

    Convierte la evidencia que llega en JSON (de Java, o de un archivo
    de ejemplo) en un SNAPSHOT de Prolog:

        snapshot(Version, ListaDeEventos)

    Decisión de diseño (ver docs/BITACORA.md):
      La evidencia NO se carga con assertz/retract. El snapshot es un
      término que se pasa como PARÁMETRO a cada pregunta. Así:
        - no hay estado global que cambie a mitad de una consulta;
        - dos consultas con el mismo snapshot dan la misma respuesta
          (lo que exige C4), y
        - cualquier respuesta pasada se puede repetir con su snapshot (C5).
      Alternativa descartada: assertz de hechos evidencia/6, que la
      rúbrica (criterio 6) considera estado global.

    Cada evento es un término:

        ev(Id, Fuente, Tipo, Quien, Donde, Cuando, Estado, Datos)

      Id      'tarj-000005'  (el id del contrato, se cita en las respuestas)
      Fuente  tarjetas | presencia | energia | radio | bitacora | temperatura | vivo
      Tipo    acceso_tarjeta | conteo_personas | corte_energia | ...
      Quien   tarjeta(Codigo)      uso de una tarjeta ('IV-07', o desconocida)
              persona(P)           persona identificada
              ambigua([P1,P2])     alias ambiguo ("doc")
              nadie
      Donde   acceso(Puerta, Desde, Hacia, ok | denegado)
              en(Modulo)           la evidencia ubica a Quien en un módulo
              conteo(Modulo, N)    sensor de presencia
              corte(Modulos)       corte de energía
              ninguno
      Cuando  t(Segundos, MargenSegundos)   desde las 00:00 UTC del 14/06/2041
              desconocida
      Estado  valido | sospechoso | ambiguo | duplicado | corrupto
      Datos   lista Clave-Valor con lo propio de cada tipo
    =================================================================== */

:- module(evidencia, [
       cargar_snapshot/2,     % +Origen, -Snapshot
       json_a_snapshot/2,     % +DictOLista, -Snapshot
       evento/2,              % +Snapshot, ?Evento
       usable/1,              % +Evento
       snapshot_version/2,    % +Snapshot, -Version
       ts_a_seg/2,            % +TextoISO, -Segundos
       hora_a_seg/2,          % +Texto, -Segundos   ("01:50", "01.50", "01:50:30", ISO)
       seg_a_hora/2           % +Segundos, -Texto   "HH:MM:SS"
   ]).

:- if(exists_source(library(json))).       % SWI-Prolog 9.3 o superior
:- use_module(library(json)).
:- else.                                    % SWI-Prolog 9.0 a 9.2
:- use_module(library(http/json)).
:- endif.
:- use_module(library(http/http_open)).
:- use_module(estacion, [resolver_persona/2]).
:- use_module(library(lists)).
:- use_module(library(apply)).

/* -------------------------------------------------------------------
   1. Cargar un snapshot
   Origen:
     archivo(Ruta)  un JSON en el disco (evidencia_ejemplo.json)
     url(URL)       Java: http://localhost:8080/evidencia?vista=corregida
   El JSON puede ser una lista de eventos, o un objeto con
   "evidencia" (lista) y "snapshot_version" (número).
   ------------------------------------------------------------------- */
cargar_snapshot(archivo(Ruta), Snap) :-
    setup_call_cleanup(
        open(Ruta, read, In, [encoding(utf8)]),
        json_read_dict(In, JSON, [null(null)]),
        close(In)),
    json_a_snapshot(JSON, Snap).
cargar_snapshot(url(URL), Snap) :-
    setup_call_cleanup(
        http_open(URL, In, [request_header('Accept'='application/json'),
                            timeout(10)]),
        ( set_stream(In, encoding(utf8)),
          json_read_dict(In, JSON, [null(null)]) ),
        close(In)),
    json_a_snapshot(JSON, Snap).

json_a_snapshot(Lista, snapshot(0, Evs)) :-
    is_list(Lista), !,
    convertir_todos(Lista, Evs).
json_a_snapshot(Dict, snapshot(Version, Evs)) :-
    is_dict(Dict),
    (   get_dict(snapshot_version, Dict, V), number(V) -> Version = V
    ;   get_dict(version, Dict, V), number(V)          -> Version = V
    ;   Version = 0
    ),
    get_dict(evidencia, Dict, Lista),
    convertir_todos(Lista, Evs).

%  Un evento JSON puede producir VARIOS términos ev/8: el principal y
%  uno por cada "mención" que ubica a otra persona (por ejemplo, en
%  radio 00:52 Petrov habla desde RAD y además dice que "la doctora
%  sigue en el B"). Todos conservan el MISMO id, para citar la fuente.
convertir_todos(Lista, Evs) :-
    maplist(convertir, Lista, Listas),
    append(Listas, Evs).

convertir(J, [Ev|Menciones]) :-
    json_a_ev(J, Ev),
    Ev = ev(Id, Fuente, Tipo, _, _, Cuando, Estado, _),
    (   campo(J, menciones, Ms), is_list(Ms)
    ->  maplist(mencion_a_ev(Id, Fuente, Tipo, Cuando, Estado), Ms, Menciones)
    ;   Menciones = []
    ).

/* -------------------------------------------------------------------
   2. De un objeto JSON a ev/8
   ------------------------------------------------------------------- */
json_a_ev(J, ev(Id, Fuente, Tipo, Quien, Donde, Cuando, Estado, Datos)) :-
    campo_atomo(J, id, Id),
    campo_atomo(J, fuente, Fuente),
    campo_atomo(J, tipo, Tipo),
    (   campo_atomo(J, estado, Estado) -> true ; Estado = valido ),
    cuando(J, Cuando),
    quien(Tipo, J, Quien),
    donde(Tipo, J, Donde),
    datos(J, Datos).

%  Quién
quien(acceso_tarjeta, J, tarjeta(T)) :- !,
    (   campo_atomo(J, tarjeta, T) -> true ; T = desconocida ).
quien(_, J, Quien) :-
    persona_de(J, Quien).

persona_de(J, persona(P)) :- campo_atomo(J, persona_id, P), !.
persona_de(J, ambigua(Ps)) :-
    campo(J, candidatos, Cs), is_list(Cs), Cs \== [], !,
    maplist(a_atomo, Cs, Ps0), sort(Ps0, Ps).
%  Sin persona_id (así guarda la BD un alias ambiguo): se resuelve el
%  texto original con la tabla de alias. "doc" -> ambigua([valcarcel, vidal]).
persona_de(J, Quien) :-
    campo(J, persona_texto, Texto), !,
    resolver_persona(Texto, Cands),
    (   Cands = [P]       -> Quien = persona(P)
    ;   Cands = [_, _|_]  -> Quien = ambigua(Cands)
    ;   Quien = nadie
    ).
persona_de(_, nadie).

%  Dónde
donde(acceso_tarjeta, J, acceso(P, De, Ha, R)) :-
    campo_atomo(J, puerta, P),
    campo_atomo(J, desde, De),
    campo_atomo(J, hacia, Ha),
    campo_atomo(J, resultado, R0), !,
    downcase_atom(R0, R1),
    ( R1 == denegado -> R = denegado ; R = ok ).
donde(conteo_personas, J, conteo(M, N)) :-
    campo_atomo(J, modulo, M),
    campo(J, personas, N), integer(N), !.
donde(corte_energia, J, corte(Ms)) :-
    campo(J, afecta, L), is_list(L), !,
    maplist(a_atomo, L, Ms).
donde(_, J, en(M)) :-
    campo_atomo(J, modulo, M), !.
donde(_, _, ninguno).

%  Cuándo (UTC). El margen viene en minutos y se guarda en segundos.
cuando(J, t(S, MargenS)) :-
    campo(J, ts_utc, TS), TS \== null,
    ts_a_seg(TS, S), !,
    %  "ts_margen_min" es el nombre de la columna en la BD y en Java;
    %  "margen_min" se acepta por compatibilidad con el ejemplo.
    (   ( campo(J, ts_margen_min, M) ; campo(J, margen_min, M) ), number(M)
    ->  MargenS is round(M * 60)
    ;   MargenS = 0
    ).
cuando(_, desconocida).

%  Datos propios del tipo (todo lo que venga en "datos").
datos(J, Datos) :-
    (   campo(J, datos, D), is_dict(D)
    ->  dict_pairs(D, _, Pares0),
        maplist(valor_dato, Pares0, Datos)
    ;   Datos = []
    ).

valor_dato(perdida_desde-V, perdida_desde-S) :- ts_a_seg(V, S), !.
valor_dato(K-V, K-A) :- string(V), !, atom_string(A, V).
valor_dato(KV, KV).

%  Una mención hereda id, fuente, tipo y estado del evento que la
%  contiene. Puede traer su propia hora (Ruiz habla a las 02:24 de
%  lo que vio "a la una y media").
mencion_a_ev(Id, Fuente, Tipo, CuandoPadre, Estado, M,
             ev(Id, Fuente, Tipo, Quien, Donde, Cuando, Estado, [mencion-true])) :-
    persona_de(M, Quien),
    (   campo_atomo(M, modulo, Mod) -> Donde = en(Mod) ; Donde = ninguno ),
    (   cuando(M, C), C \== desconocida -> Cuando = C ; Cuando = CuandoPadre ).

/* -------------------------------------------------------------------
   3. Consultar un snapshot
   ------------------------------------------------------------------- */
evento(snapshot(_, Evs), Ev) :- member(Ev, Evs).

snapshot_version(snapshot(V, _), V).

%  Los duplicados y corruptos se GUARDAN, pero no sirven como prueba.
%  Los sospechosos y ambiguos sí se usan, marcados en la respuesta.
usable(ev(_, _, _, _, _, _, Estado, _)) :-
    \+ memberchk(Estado, [duplicado, corrupto]).

/* -------------------------------------------------------------------
   4. Horas
   Origen: 2041-06-14T00:00:00Z = segundo 0. Las fechas de días
   anteriores (bitácora 12/06) quedan negativas, y está bien.
   ------------------------------------------------------------------- */
origen_epoch(E0) :- parse_time('2041-06-14T00:00:00Z', iso_8601, E0).

ts_a_seg(Texto, S) :-
    text_to_string(Texto, T0),
    (   sub_string(T0, _, 1, 0, "Z") -> T = T0
    ;   string_concat(T0, "Z", T)        % sin zona = UTC (la estación usa UTC)
    ),
    parse_time(T, iso_8601, E),
    origen_epoch(E0),
    S is round(E - E0).

%  Acepta "01:50", "01.50" (formato de presencia), "01:50:30" o ISO.
hora_a_seg(Texto, S) :-
    text_to_string(Texto, T),
    (   sub_string(T, _, _, _, "T")
    ->  ts_a_seg(T, S)
    ;   split_string(T, ":.", " ", Partes),
        maplist(number_string, Ns, Partes),
        once(hms(Ns, S))
    ).

hms([H, M],    S) :- valida(H, M, 0), S is H*3600 + M*60.
hms([H, M, X], S) :- valida(H, M, X), S is H*3600 + M*60 + X.

valida(H, M, X) :-
    integer(H), integer(M), integer(X),
    between(0, 23, H), between(0, 59, M), between(0, 59, X).

seg_a_hora(S, Texto) :-
    S1 is round(S),
    H is S1 // 3600, M is (S1 mod 3600) // 60, X is S1 mod 60,
    format(atom(Texto), "~|~`0t~d~2+:~|~`0t~d~2+:~|~`0t~d~2+", [H, M, X]).

/* -------------------------------------------------------------------
   5. Ayudas para leer el JSON
   Un campo puede venir arriba o dentro de "datos" (así lo guarda la
   BD en la columna JSONB). null se trata como ausente.
   ------------------------------------------------------------------- */
campo(J, K, V) :- get_dict(K, J, V), V \== null, !.
campo(J, K, V) :- get_dict(datos, J, D), is_dict(D), get_dict(K, D, V), V \== null.

campo_atomo(J, K, A) :- campo(J, K, V), a_atomo(V, A).

a_atomo(V, A) :- atom(V), !, A = V.
a_atomo(V, A) :- string(V), !, atom_string(A, V).
a_atomo(V, A) :- number(V), atom_number(A, V).
