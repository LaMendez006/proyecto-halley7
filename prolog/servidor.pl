:- encoding(utf8).
/*  ===================================================================
    Halley-7 · servidor.pl — el razonador como servicio HTTP
    Responsable: Integrante 3 (Prolog, capacidad C2)

    Arranque (desde la raíz del repositorio):
        swipl prolog/servidor.pl
    Puerto: HALLEY_PROLOG_PORT (config/halley.env), por defecto 8082.

    Endpoints
      GET  /ping       {"servicio":"prolog","ok":true}
      POST /preguntar  recibe una consulta JSON y devuelve la respuesta
                       con su evidencia (formato en docs/contrato.md)

    ¿De dónde sale la evidencia de cada consulta? En este orden:
      1. "evidencia" dentro de la misma petición: es lo normal; Java
         manda el snapshot con el que quiere la respuesta (C4: dos
         consultas con el mismo snapshot dan la misma respuesta).
      2. Si no viene, se pide a Java:
           GET $HALLEY_JAVA_URL/evidencia?vista=<vista>
      3. Si Java no responde y HALLEY_PROLOG_EJEMPLO=si (desarrollo),
         se usa prolog/evidencia_ejemplo.json.
    La respuesta SIEMPRE dice cuál se usó ("origen_evidencia"), para
    que nunca se confunda el ejemplo con la evidencia real.

    Robustez: cada consulta tiene un límite de tiempo (10 s), así
    ninguna pregunta puede colgar el servicio, y cualquier error se
    devuelve como JSON claro, nunca como una respuesta inventada.
    =================================================================== */

:- module(servidor, [iniciar/1, detener/1, atender/3]).

:- use_module(library(http/thread_httpd)).
:- use_module(library(http/http_dispatch)).
:- use_module(library(http/http_json)).
:- if(exists_source(library(json))).       % SWI-Prolog 9.3 o superior
:- use_module(library(json)).
:- else.                                    % SWI-Prolog 9.0 a 9.2
:- use_module(library(http/json)).
:- endif.
:- use_module(library(time)).
:- use_module(library(lists)).
:- use_module(library(apply)).

:- use_module(estacion).
:- use_module(evidencia).
:- use_module(reglas).

%  Carpeta de este archivo (para encontrar evidencia_ejemplo.json).
:- prolog_load_context(directory, D),
   asserta(dir_servidor(D)).
%  (Es el único assert del componente: guarda una constante de
%   configuración al cargar; no es evidencia ni cambia después.)

:- http_handler(root(ping),      ping,      [method(get)]).
:- http_handler(root(preguntar), preguntar, [method(post)]).

/* -------------------------------------------------------------------
   Arranque y parada
   ------------------------------------------------------------------- */
%  Solo arranca solo si se ejecutó ESTE archivo (swipl prolog/servidor.pl).
%  Si lo carga otro archivo (tests.plt), no arranca ni se queda bloqueado.
:- prolog_load_context(file, Este),
   (   current_prolog_flag(associated_file, Este)
   ->  initialization(main, main)
   ;   true
   ).

main :-
    puerto(Puerto),
    iniciar(Puerto),
    format(user_error, "Razonador Prolog escuchando en el puerto ~w~n", [Puerto]),
    thread_get_message(_).          % queda vivo hasta que lo detengan

iniciar(Puerto) :-
    http_server(http_dispatch, [port(Puerto), workers(8)]).

detener(Puerto) :-
    http_stop_server(Puerto, []).

puerto(P) :-
    (   getenv('HALLEY_PROLOG_PORT', A), atom_number(A, P0) -> P = P0 ; P = 8082 ).

url_java(U) :-
    (   getenv('HALLEY_JAVA_URL', U0) -> U = U0
    ;   getenv('HALLEY_JAVA_PORT', P)  -> format(atom(U), "http://127.0.0.1:~w", [P])
    ;   U = 'http://127.0.0.1:8080'
    ).

/* -------------------------------------------------------------------
   Handlers
   ------------------------------------------------------------------- */
ping(_Request) :-
    reply_json_dict(_{servicio: "prolog", ok: true}).

preguntar(Request) :-
    catch(http_read_json_dict(Request, Entrada, [value_string_as(string)]),
          _, fail),
    !,
    catch(call_with_time_limit(10, atender(Entrada, Salida, Estado)),
          Error,
          error_a_json(Error, Salida, Estado)),
    reply_json_dict(Salida, [status(Estado)]).
preguntar(_Request) :-
    reply_json_dict(_{error: "el cuerpo debe ser JSON válido"}, [status(400)]).

error_a_json(time_limit_exceeded, _{error: "la consulta superó el límite de 10 s"}, 503) :- !.
error_a_json(sin_evidencia(Motivo), _{error: Motivo}, 503) :- !.
error_a_json(E, _{error: Texto}, 500) :-
    format(string(Texto), "error interno: ~q", [E]).

/* -------------------------------------------------------------------
   atender(+EntradaDict, -SalidaDict, -EstadoHTTP)
   Separado del handler para poder probarlo sin red (tests.plt).
   ------------------------------------------------------------------- */
atender(Entrada, Salida, 200) :-
    obtener_snapshot(Entrada, Snap, Origen),
    (   dict_a_pregunta(Entrada, Pregunta)
    ->  responder(Snap, Pregunta, resp(R, Ids, Razon, Detalle))
    ;   R = no_se_puede_saber, Ids = [], Detalle = [],
        Razon = "faltan campos o la pregunta no es válida (ver docs/contrato.md)"
    ),
    snapshot_version(Snap, Version),
    maplist(det_a_dict, Detalle, DetalleJSON),
    (   get_dict(pregunta, Entrada, NombreP) -> true ; NombreP = null ),
    Salida = _{ pregunta: NombreP,
                resultado: R,
                evidencia: Ids,
                razon: Razon,
                detalle: DetalleJSON,
                snapshot_version: Version,
                origen_evidencia: Origen }.

det_a_dict(det(Clave, R, Ids, Razon),
           _{clave: Clave, resultado: R, evidencia: Ids, razon: Razon}).

%  El snapshot: de la petición, de Java o (en desarrollo) del ejemplo.
obtener_snapshot(Entrada, Snap, peticion) :-
    get_dict(evidencia, Entrada, Lista), is_list(Lista), !,
    (   get_dict(snapshot_version, Entrada, V), number(V)
    ->  json_a_snapshot(_{snapshot_version: V, evidencia: Lista}, Snap)
    ;   json_a_snapshot(Lista, Snap)
    ).
obtener_snapshot(Entrada, Snap, java) :-
    vista(Entrada, Vista),
    url_java(Base),
    format(atom(URL), "~w/evidencia?vista=~w", [Base, Vista]),
    catch(cargar_snapshot(url(URL), Snap), _, fail), !.
obtener_snapshot(_, Snap, ejemplo) :-
    getenv('HALLEY_PROLOG_EJEMPLO', si), !,
    dir_servidor(D),
    atom_concat(D, '/evidencia_ejemplo.json', F),
    cargar_snapshot(archivo(F), Snap).
obtener_snapshot(_, _, _) :-
    throw(sin_evidencia("no llegó evidencia en la petición y Java no respondió; no se inventa una respuesta")).

vista(Entrada, V) :-
    (   get_dict(vista, Entrada, V0), memberchk(V0, ["original", "corregida"])
    ->  atom_string(V, V0)
    ;   V = corregida
    ).

/* -------------------------------------------------------------------
   De JSON a la pregunta de reglas:responder/3
     {"pregunta":"quien_pudo_estar","modulo":"ALM","desde":"01:50","hasta":"02:00"}
     {"pregunta":"donde_pudo_estar","persona":"Irene","hora":"02:20"}
     {"pregunta":"recorrido_posible","persona":"valcarcel",
      "paradas":[{"modulo":"GEN","hora":"01:41"},{"modulo":"ALM","hora":"01:50"}]}
     {"pregunta":"quien_pudo_usar_tarjeta","tarjeta":"LP-04","hora":"01:39:47"}
   Las horas pueden ser "HH:MM", "HH:MM:SS", "HH.MM" o ISO 8601.
   ------------------------------------------------------------------- */
dict_a_pregunta(J, quien_pudo_estar(M, D, H)) :-
    get_dict(pregunta, J, "quien_pudo_estar"), !,
    atomo(J, modulo, M), hora(J, desde, D), hora(J, hasta, H).
dict_a_pregunta(J, donde_pudo_estar(P, T)) :-
    get_dict(pregunta, J, "donde_pudo_estar"), !,
    get_dict(persona, J, P), string(P), hora(J, hora, T).
dict_a_pregunta(J, recorrido_posible(P, Paradas)) :-
    get_dict(pregunta, J, "recorrido_posible"), !,
    get_dict(persona, J, P), string(P),
    get_dict(paradas, J, Ps), is_list(Ps), Ps \== [],
    maplist(parada, Ps, Paradas).
dict_a_pregunta(J, quien_pudo_usar_tarjeta(C, T)) :-
    get_dict(pregunta, J, "quien_pudo_usar_tarjeta"), !,
    atomo(J, tarjeta, C), hora(J, hora, T).

parada(J, parada(M, T)) :- atomo(J, modulo, M), hora(J, hora, T).

atomo(J, K, A) :- get_dict(K, J, S), string(S), atom_string(A, S).
hora(J, K, T)  :- get_dict(K, J, S), hora_a_seg(S, T).
