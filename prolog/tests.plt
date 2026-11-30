:- encoding(utf8).
/*  ===================================================================
    Halley-7 · tests.plt — pruebas del razonador Prolog
    Ejecutar desde la raíz del repositorio:
        swipl -g run_tests -t halt prolog/tests.plt
    =================================================================== */

:- use_module(library(plunit)).
:- use_module(library(csv)).
:- use_module(library(lists)).
:- if(exists_source(library(json))).       % SWI-Prolog 9.3 o superior
:- use_module(library(json)).
:- else.                                    % SWI-Prolog 9.0 a 9.2
:- use_module(library(http/json)).
:- endif.

%  Carpeta de este archivo, para cargar los módulos y los CSV con
%  rutas que funcionen desde cualquier carpeta.
:- prolog_load_context(directory, Dir),
   asserta(user:dir_tests(Dir)).

:- dir_tests(D), atom_concat(D, '/estacion.pl', F), use_module(F).
:- dir_tests(D), atom_concat(D, '/evidencia.pl', F), use_module(F).
:- dir_tests(D), atom_concat(D, '/reglas.pl', F), use_module(F).
:- dir_tests(D), atom_concat(D, '/servidor.pl', F), use_module(F).
:- use_module(library(http/http_open)).
:- use_module(library(http/http_client)).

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

test(alias_con_articulo) :-
    resolver_persona("el doc", [valcarcel, vidal]),
    resolver_persona("La doctora", [valcarcel, vidal]).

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

%  Formato de Java: margen en "ts_margen_min" y desde/hacia dentro de "datos".
test(formato_java) :-
    atom_json_dict('[{"id":"tarj-000005","fuente":"tarjetas","tipo":"acceso_tarjeta","tarjeta":"IV-07","puerta":"P4","ts_utc":"2041-06-14T01:20:33Z","ts_margen_min":2,"estado":"valido","datos":{"desde":"LAB-B","hacia":"GEN","resultado":"OK"}}]', L, []),
    json_a_snapshot(L, snapshot(0, [ev(_, _, _, tarjeta('IV-07'), acceso('P4', 'LAB-B', 'GEN', ok), t(4833, 120), valido, _)])).

%  La BD guarda persona_id NULL cuando el alias es ambiguo: Prolog
%  resuelve persona_texto con la tabla de alias.
test(persona_texto_ambiguo) :-
    atom_json_dict('[{"id":"b-1","fuente":"bitacora","tipo":"nota_bitacora","persona_texto":"el doc","persona_id":null,"modulo":"DOR","ts_utc":"2041-06-14T01:50:00Z","estado":"ambiguo","crudo":"..."},{"id":"r-1","fuente":"radio","tipo":"mensaje_radio","persona_texto":"Luka","ts_utc":"2041-06-14T02:31:00Z","estado":"valido","crudo":"..."}]', L, []),
    json_a_snapshot(L, snapshot(0, [ev('b-1', _, _, Q1, en('DOR'), _, _, _),
                                    ev('r-1', _, _, persona(petrov), ninguno, _, _, _)])),
    Q1 == ambigua([valcarcel, vidal]).   % "el doc" -> "doc" (sin artículo)

test(persona_texto_doc) :-
    atom_json_dict('[{"id":"b-2","fuente":"bitacora","tipo":"nota_bitacora","persona_texto":"doc","ts_utc":"2041-06-14T01:50:00Z","estado":"ambiguo","crudo":"..."}]', L, []),
    json_a_snapshot(L, snapshot(0, [ev('b-2', _, _, ambigua([valcarcel, vidal]), _, _, _, _)])).

%  Lo mismo desde una lista JSON (como llegará en POST /preguntar).
test(desde_lista_json) :-
    atom_json_dict('[{"id":"x-1","fuente":"vivo","tipo":"lectura_temperatura","modulo":"ALM","ts_utc":"2041-06-14T03:00:00Z","estado":"valido"}]', L, []),
    json_a_snapshot(L, snapshot(0, [ev('x-1', vivo, lectura_temperatura, nadie, en('ALM'), t(10800, 0), valido, [])])).

:- end_tests(evidencia).

/* -------------------------------------------------------------------
   Parte 3: reglas.pl
   ------------------------------------------------------------------- */
:- begin_tests(reglas).

preg(Q, R, Ids, Detalle) :-
    snap_ejemplo(S), responder(S, Q, resp(R, Ids, _, Detalle)).

det_de(Clave, Detalle, R) :- memberchk(det(Clave, R, _, _), Detalle).

%  La ventana se deduce de energía: 01:40 a 02:15 (no de la radio).
test(ventana_apagon) :-
    snap_ejemplo(S),
    ventana_sin_datos(S, 6000, 8100, ['ener-000002', 'ener-000003']).

%  El anillo tiene ciclo: la búsqueda termina y da un número finito
%  de caminos (dos sentidos del anillo para COM -> GEN).
test(termina_con_ciclos) :-
    findall(C, camino('COM', 'GEN', [], si, C), Cs),
    length(Cs, 2).

test(tiempo_minimo_anillo) :-
    tiempo_minimo('COM', 'GEN', [], si, 240).        % COM-RAD-GEN

test(sin_acceso_no_hay_camino, [fail]) :-
    tiempo_minimo('GEN', 'ALM', ['IV-07'], no, _).   % Valcárcel sin P7, con luz

test(apagon_desbloquea_puertas) :-
    tiempo_minimo('GEN', 'ALM', ['IV-07'], si, 120).

test(palanca_p8_sin_tarjeta) :-
    tiempo_minimo('ALM', 'EXT', [], no, 120).

%  Petrov reportó la tarjeta perdida el 12/06: el 14/06 no la tiene.
test(petrov_sin_tarjeta) :-
    snap_ejemplo(S), llaves(S, petrov, 3600, []), llaves(S, ruiz, 3600, ['MR-03']).

%  Las cinco posiciones de Valcárcel salen de evidencia usable (el
%  duplicado tarj-000006 no cuenta).
test(posiciones_valcarcel) :-
    snap_ejemplo(S), posiciones(S, valcarcel, Ps),
    findall(Id, member(p(_, _, _, Id), Ps), Ids),
    Ids == ['tarj-000002', 'tarj-000003', 'tarj-000005', 'radio-000009'].

%  1) Presencia contó 0 en ALM a la 01:30: imposible para todos.
test(presencia_cero_imposible) :-
    preg(quien_pudo_estar('ALM', "01:30", "01:30"), imposible, ['pres-000008'], _).

%  2) ALM entre 01:50 y 02:00 cae en el apagón: no se puede saber.
test(apagon_no_se_puede_saber) :-
    preg(quien_pudo_estar('ALM', "01:50", "02:00"), no_se_puede_saber, Ids, D),
    memberchk('ener-000002', Ids),
    det_de(valcarcel, D, no_se_puede_saber).

%  3) Valcárcel en LAB-B a las 00:40: posible (entre 00:30 y 01:20);
%     Petrov imposible (sin tarjeta no cruza P4 ni P3, y hay luz).
test(posible_entre_posiciones) :-
    preg(quien_pudo_estar('LAB-B', "00:40", "00:40"), posible, _, D),
    det_de(valcarcel, D, posible),
    det_de(petrov, D, imposible).

%  4) Evidencia directa.
test(evidencia_directa) :-
    preg(quien_pudo_estar('GEN', "01:20", "01:21"), posible, Ids, D),
    memberchk('tarj-000005', Ids), det_de(valcarcel, D, posible).

%  5) Dónde pudo estar Irene a las 02:20: presencia descarta LAB-B, GEN
%     y ALM; EXT (sin sensor) queda abierto.
test(donde_irene_0220) :-
    preg(donde_pudo_estar("Irene", "02:20"), no_se_puede_saber, _, D),
    det_de('GEN', D, imposible), det_de('ALM', D, imposible),
    det_de('LAB-B', D, imposible), det_de('EXT', D, no_se_puede_saber).

%  6) Recorrido GEN -> ALM con luz: imposible (Valcárcel sin P7).
test(recorrido_sin_acceso) :-
    preg(recorrido_posible(valcarcel, [parada('GEN', "01:00"), parada('ALM', "01:10")]),
         imposible, _, _).

%  7) El mismo recorrido durante el apagón, hasta el exterior: posible.
test(recorrido_en_apagon) :-
    preg(recorrido_posible(valcarcel, [parada('GEN', "01:41"), parada('ALM', "01:50"),
                                       parada('EXT', "01:55")]), posible, _, _).

%  8) Tramo demasiado corto.
test(recorrido_sin_tiempo) :-
    preg(recorrido_posible(ruiz, [parada('RAD', "01:35:02"), parada('LAB-A', "01:36")]),
         imposible, _, _).

%  9) LP-04 a las 01:39:47: la tarjeta estaba perdida; Petrov posible
%     solo si la recuperó, y se cita la bitácora del 12/06.
test(tarjeta_perdida) :-
    preg(quien_pudo_usar_tarjeta('LP-04', "01:39:47"), posible, Ids, D),
    memberchk('bita-000002', Ids), memberchk('tarj-000009', Ids),
    det_de(petrov, D, posible).

%  10) Tarjeta no perdida: el dueño es posible; los demás, como mucho,
%      no se puede saber (nunca "posible" sin evidencia).
test(tarjeta_normal) :-
    preg(quien_pudo_usar_tarjeta('IV-07', "01:20:33"), posible, _, D),
    det_de(valcarcel, D, posible),
    \+ ( member(det(X, posible, _, _), D), X \== valcarcel ).

%  11) "doc" es ambiguo: se responde por cada candidato.
test(alias_ambiguo) :-
    preg(donde_pudo_estar("doc", "01:00"), no_se_puede_saber, _, D),
    length(D, 2), det_de(vidal, D, _), det_de(valcarcel, D, _).

%  12) Ninguna pregunta deja al sistema sin responder.
test(pregunta_desconocida) :-
    preg(cualquier_cosa(1), no_se_puede_saber, [], []).
test(persona_desconocida) :-
    preg(donde_pudo_estar("Fulano", "01:00"), no_se_puede_saber, [], []).
test(tarjeta_sin_uso) :-
    preg(quien_pudo_usar_tarjeta('JS-01', "01:00"), no_se_puede_saber, [], []).

:- end_tests(reglas).

/* -------------------------------------------------------------------
   Parte 4: servidor.pl
   ------------------------------------------------------------------- */
:- begin_tests(servidor).

json(Texto, Dict) :- atom_json_dict(Texto, Dict, [value_string_as(string)]).

%  Sin red: atender/3 con la evidencia dentro de la petición.
test(evidencia_en_la_peticion) :-
    json('{"pregunta":"quien_pudo_estar","modulo":"ALM","desde":"03:00","hasta":"03:00",
           "snapshot_version":7,
           "evidencia":[{"id":"v-1","fuente":"vivo","tipo":"conteo_personas","modulo":"ALM",
                         "personas":0,"ts_utc":"2041-06-14T03:00:00Z","estado":"valido"}]}', E),
    atender(E, S, 200),
    S.resultado == imposible, S.evidencia == ['v-1'],
    S.snapshot_version == 7, S.origen_evidencia == peticion.

test(faltan_campos_igual_responde) :-
    json('{"pregunta":"quien_pudo_estar","modulo":"ALM","evidencia":[]}', E),
    atender(E, S, 200),
    S.resultado == no_se_puede_saber.

test(recorrido_desde_json) :-
    snap_json(Evs),
    json('{"pregunta":"recorrido_posible","persona":"valcarcel",
           "paradas":[{"modulo":"GEN","hora":"01:00"},{"modulo":"ALM","hora":"01:10"}]}', E0),
    E = E0.put(evidencia, Evs),
    atender(E, S, 200),
    S.resultado == imposible.

snap_json(Evs) :-
    dir_tests(D), atom_concat(D, '/evidencia_ejemplo.json', F),
    setup_call_cleanup(open(F, read, In, [encoding(utf8)]),
                       json_read_dict(In, J, [value_string_as(string)]), close(In)),
    Evs = J.evidencia.

%  Con red: se levanta en un puerto de prueba y se consulta por HTTP.
test(http_ping_y_preguntar, [setup(iniciar(18082)), cleanup(detener(18082))]) :-
    http_open('http://localhost:18082/ping', In, []),
    json_read_dict(In, P, []), close(In),
    P.ok == true,
    snap_json(Evs),
    atom_json_dict(Cuerpo, _{pregunta: "quien_pudo_usar_tarjeta", tarjeta: "LP-04",
                             hora: "01:39:47", evidencia: Evs}, []),
    http_post('http://localhost:18082/preguntar',
              atom('application/json', Cuerpo), R, [json_object(dict)]),
    R.resultado == "posible",
    memberchk("bita-000002", R.evidencia).

:- end_tests(servidor).
