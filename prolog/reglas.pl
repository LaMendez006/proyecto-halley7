:- encoding(utf8).
/*  ===================================================================
    Halley-7 · reglas.pl
    Responsable: Integrante 3 (Prolog, capacidad C2)

    El razonamiento: rutas sin ciclos, tiempo mínimo, ventana del
    apagón y las cuatro preguntas de los investigadores.

    Toda pregunta recibe el SNAPSHOT como primer argumento (ver
    evidencia.pl): no hay assert ni estado global.

    Cada respuesta es:
        resp(Resultado, IdsEvidencia, Razon, Detalle)
      Resultado  posible | imposible | no_se_puede_saber
      Detalle    lista de det(Clave, Resultado, Ids, Razon), una por
                 persona o por módulo, según la pregunta.

    REGLA DE HONESTIDAD (docs/no_se_puede_saber.md):
      - posible           hay evidencia que lo ubica ahí, o entre dos
                          posiciones conocidas le alcanzaba el tiempo y
                          tenía acceso (fuera del apagón).
      - imposible         SOLO con evidencia concreta en contra: el
                          tiempo no alcanza, le falta acceso con las
                          puertas funcionando, o presencia contó 0.
      - no_se_puede_saber el intervalo cae en el apagón (sin registros
                          de tarjetas ni presencia), o no hay ninguna
                          posición conocida antes o después.
      "No hay registro" NUNCA se convierte en "no estuvo": eso sería
      negación por falla confundida con falsedad.
    =================================================================== */

:- module(reglas, [
       ventana_sin_datos/4,      % +Snap, -Inicio, -Fin, -Ids
       llaves/4,                 % +Snap, +Persona, +T, -Tarjetas
       camino/5,                 % +Origen, +Destino, +Llaves, +Apagon, -Camino
       tiempo_minimo/5,          % +Origen, +Destino, +Llaves, +Apagon, -Segundos
       posiciones/3,             % +Snap, +Persona, -Posiciones
       quien_pudo_estar/5,       % +Snap, +Modulo, +Desde, +Hasta, -Resp
       donde_pudo_estar/4,       % +Snap, +Persona, +Hora, -Resp
       recorrido_posible/4,      % +Snap, +Persona, +Paradas, -Resp
       quien_pudo_usar_tarjeta/4,% +Snap, +Tarjeta, +Hora, -Resp
       responder/3               % +Snap, +Pregunta, -Resp
   ]).

:- use_module(estacion).
:- use_module(evidencia).
:- use_module(library(lists)).
:- use_module(library(apply)).
:- use_module(library(aggregate)).

/* ===================================================================
   1. VENTANA DEL APAGÓN
   Se DEDUCE de la evidencia (no está escrita a mano):
     inicio = primer corte registrado por el medidor de energía (01:40)
     fin    = primer restablecimiento posterior del medidor (02:15)
   La radio (01:47, 02:23) y la bitácora (01:50 aprox.) son la hora en
   que alguien REPORTÓ el corte o la vuelta de la luz, no la hora del
   hecho. Lo confirma tarjetas.csv: hay lecturas a las 02:18 y 02:22,
   y los lectores solo funcionan con energía. Alternativa descartada:
   cerrar la ventana a las 02:23 (radio); queda en la bitácora.
   =================================================================== */
ventana_sin_datos(Snap, Ini, Fin, Ids) :-
    aggregate_all(min(T, Id),
                  ( evento(Snap, E), usable(E),
                    E = ev(Id, energia, corte_energia, _, _, t(T, _), _, _) ),
                  min(Ini, IdC)),
    (   aggregate_all(min(T, Id),
                      ( evento(Snap, E), usable(E),
                        E = ev(Id, energia, energia_restablecida, _, _, t(T, _), _, _),
                        T > Ini ),
                      min(Fin, IdR))
    ->  Ids = [IdC, IdR]
    ;   Fin = 1.0e12, Ids = [IdC]          % aún sin restablecer
    ).

%  ¿El intervalo [A,B] toca el apagón?  Apagon = si | no
apagon_en(Snap, A, B, Ap) :-
    (   ventana_sin_datos(Snap, I, F, _), A =< F, I =< B
    ->  Ap = si
    ;   Ap = no
    ).

/* ===================================================================
   2. MOVIMIENTO POR LA ESTACIÓN
   =================================================================== */

%  llaves(+Snap, +Persona, +T, -Tarjetas): qué tarjetas tiene la persona
%  a la hora T. Si la evidencia dice que perdió su tarjeta antes de T
%  (bitácora 12/06: Petrov), NO la tiene.
llaves(Snap, P, T, Llaves) :-
    (   tarjeta(C, P)
    ->  (   perdida(Snap, C, Desde, _), Desde =< T
        ->  Llaves = []
        ;   Llaves = [C]
        )
    ;   Llaves = []
    ).

perdida(Snap, C, Desde, Id) :-
    evento(Snap, E), usable(E),
    E = ev(Id, _, _, _, _, _, _, Datos),
    memberchk(tarjeta_perdida-C, Datos),
    memberchk(perdida_desde-Desde, Datos).

%  ¿Se puede cruzar la puerta?
%    - no tiene lector (P1, P6);
%    - alguna de las tarjetas que lleva la abre;
%    - tiene palanca sin registro (P8);
%    - es el apagón: las puertas internas se desbloquean por seguridad.
cruza(Llaves, Apagon, Pu) :-
    (   puerta(Pu, _, _, no)                  -> true
    ;   member(C, Llaves), acceso(C, Pu)      -> true
    ;   palanca_sin_registro(Pu)              -> true
    ;   Apagon == si
    ).

%  camino(+Origen, +Destino, +Llaves, +Apagon, -Camino)
%  Búsqueda en profundidad con BACKTRACKING. La lista de visitados
%  impide volver a un módulo: por eso termina aunque la estación sea
%  un anillo (grafo con ciclo).
camino(O, D, Ll, Ap, Camino) :-
    camino_(O, D, Ll, Ap, [O], Camino).

camino_(D, D, _, _, _, [D]).
camino_(A, D, Ll, Ap, Visitados, [A|Resto]) :-
    A \== D,
    conectado(A, B, Pu),
    \+ memberchk(B, Visitados),
    cruza(Ll, Ap, Pu),
    camino_(B, D, Ll, Ap, [B|Visitados], Resto).

%  Menor número de pasillos x 2 minutos. Falla si no hay camino.
tiempo_minimo(O, D, Ll, Ap, Seg) :-
    aggregate_all(min(N),
                  ( camino(O, D, Ll, Ap, C), length(C, L), N is L - 1 ),
                  Min),
    tiempo_pasillo(TP),
    Seg is Min * TP.

/* ===================================================================
   3. DÓNDE ESTUVO CADA PERSONA SEGÚN LA EVIDENCIA
   p(T, Margen, Modulo, IdEvidencia)
   =================================================================== */

%  Uso de SU tarjeta, válido: OK la deja en "hacia"; DENEGADO, en "desde".
%  Un uso SOSPECHOSO (LP-04, tarjeta perdida) no se atribuye al dueño.
pos(Snap, P, p(T, Mg, M, Id)) :-
    evento(Snap, E), usable(E),
    E = ev(Id, _, acceso_tarjeta, tarjeta(C), acceso(_, De, Ha, R), t(T, Mg), valido, _),
    tarjeta(C, P),
    ( R == ok -> M = Ha ; M = De ).
%  Cualquier otra evidencia que ubique a una persona identificada
%  ("aquí radio", "escribo en el comedor", testimonio de Ruiz).
pos(Snap, P, p(T, Mg, M, Id)) :-
    evento(Snap, E), usable(E),
    E = ev(Id, _, Tipo, persona(P), en(M), t(T, Mg), _, _),
    Tipo \== lectura_temperatura.

posiciones(Snap, P, Ps) :-
    findall(X, pos(Snap, P, X), L),
    sort(L, Ps).                       % ordenadas por hora

%  Huecos entre posiciones consecutivas. "ninguna" = sin límite
%  (no sabemos dónde estaba antes de la primera o después de la última).
huecos([], [hueco(ninguna, ninguna)]).
huecos([P|Ps], [hueco(ninguna, P)|Hs]) :- huecos_tras([P|Ps], Hs).

huecos_tras([P], [hueco(P, ninguna)]).
huecos_tras([P1, P2|Ps], [hueco(P1, P2)|Hs]) :- huecos_tras([P2|Ps], Hs).

/* ===================================================================
   4. ¿PUDO ESTAR LA PERSONA P EN EL MÓDULO M EN [D, H]?
   El corazón de las cuatro preguntas.
   Extra = tarjetas adicionales que se supone que lleva (para la
   pregunta de quién usó una tarjeta).
   =================================================================== */
clasificar(Snap, P, Extra, M, D, H, det(P, R, Ids, Razon)) :-
    posiciones(Snap, P, Ps),
    anclas(Ps, D, H, IdsA),
    llaves(Snap, P, D, Ll0), append(Extra, Ll0, Ll),
    huecos(Ps, Hs),
    findall(K, ( member(Hu, Hs), factible(Snap, Ll, Hu, M, D, H, K) ), Ks),
    (   cero_en(Snap, M, D, H, IdC)
    ->  R = imposible, Ids = [IdC],
        texto(Razon, "el sensor de presencia contó 0 personas en ~w a esa hora", [M])
    ;   directa(Ps, M, D, H, IdD)
    ->  R = posible, Ids = [IdD],
        texto(Razon, "hay evidencia que lo ubica en ~w en ese momento", [M])
    ;   Ks == []
    ->  R = imposible, Ids = IdsA,
        texto(Razon, "con sus posiciones conocidas no le alcanza el tiempo o le falta acceso para estar en ~w", [M])
    ;   ambigua_en(Snap, P, M, D, H, IdAm, Texto)
    ->  R = posible, sort([IdAm|IdsA], Ids),
        texto(Razon, "evidencia ambigua: ~w (puede referirse a más de una persona)", [Texto])
    ;   ventana_sin_datos(Snap, I, F, IdsV), D =< F, I =< H
    ->  R = no_se_puede_saber, append(IdsV, IdsA, Ids0), sort(Ids0, Ids),
        texto(Razon, "pudo llegar, pero el intervalo cae en el apagón: no hay registros a favor ni en contra", [])
    ;   memberchk(cerrado, Ks)
    ->  R = posible, Ids = IdsA,
        texto(Razon, "entre sus posiciones conocidas le alcanzaba el tiempo y tenía acceso", [])
    ;   R = no_se_puede_saber, Ids = IdsA,
        texto(Razon, "no hay registros de su ubicación que lo confirmen o lo descarten", [])
    ).

%  Presencia contó 0 en M y todo el intervalo cae en ese minuto.
cero_en(Snap, M, D, H, Id) :-
    evento(Snap, E), usable(E),
    E = ev(Id, _, _, _, conteo(M, 0), t(Tc, _), _, _),   % archivo o en vivo
    D >= Tc, H < Tc + 60, !.

%  Una posición conocida en M dentro del intervalo (con su margen).
directa(Ps, M, D, H, Id) :-
    member(p(T, Mg, M, Id), Ps),
    T + Mg >= D, T - Mg =< H, !.

%  Evidencia con alias ambiguo que incluye a P ("la doctora sigue en el B").
ambigua_en(Snap, P, M, D, H, Id, Crudo) :-
    evento(Snap, E), usable(E),
    E = ev(Id, _, _, ambigua(Cands), en(M), t(T, Mg), _, _),
    memberchk(P, Cands),
    T + Mg >= D, T - Mg =< H,
    format(atom(Crudo), "~w en ~w (candidatos: ~w)", [Id, M, Cands]), !.

%  factible(+Snap, +Llaves, +Hueco, +M, +D, +H, -Tipo)
%  Dentro de un hueco, ¿hay un instante t en [D,H] en que pudo estar en M?
%    llegada más temprana  A = T1 - margen + tiempo(X -> M)
%    salida más tardía     B = T2 + margen - tiempo(M -> Y)
%  Es factible si max(A, D) =< min(B, H).
%  El apagón (puertas desbloqueadas) solo ayuda en el tramo que lo toca:
%  la ida se evalúa en [T1, H] y la vuelta en [D, T2].
factible(Snap, Ll, hueco(Prev, Next), M, D, H, Tipo) :-
    inicio(Prev, D, Lo), fin(Next, H, Hi),
    apagon_en(Snap, Lo, H, ApIda),
    apagon_en(Snap, D, Hi, ApVuelta),
    llegada(Prev, M, Ll, ApIda, D, A),
    salida(Next, M, Ll, ApVuelta, H, B),
    max(A, D) =< min(B, H),
    ( Prev \== ninguna, Next \== ninguna -> Tipo = cerrado ; Tipo = abierto ).

inicio(ninguna, D, D).
inicio(p(T, Mg, _, _), _, Lo) :- Lo is T - Mg.
fin(ninguna, H, H).
fin(p(T, Mg, _, _), _, Hi) :- Hi is T + Mg.

llegada(ninguna, _, _, _, D, D).
llegada(p(T, Mg, X, _), M, Ll, Ap, _, A) :-
    tiempo_minimo(X, M, Ll, Ap, S), A is T - Mg + S.

salida(ninguna, _, _, _, H, H).
salida(p(T, Mg, Y, _), M, Ll, Ap, _, B) :-
    tiempo_minimo(M, Y, Ll, Ap, S), B is T + Mg - S.

%  Las posiciones que "rodean" al intervalo: la última antes de H y la
%  primera después de D. Son la evidencia que se cita.
anclas(Ps, D, H, Ids) :-
    findall(T-Id, ( member(p(T, Mg, _, Id), Ps), T - Mg =< H ), Antes),
    findall(T-Id, ( member(p(T, Mg, _, Id), Ps), T + Mg >= D ), Despues),
    ( last_id(Antes, I1) -> L1 = [I1] ; L1 = [] ),
    ( Despues = [_-I2|_] -> L2 = [I2] ; L2 = [] ),
    append(L1, L2, L), sort(L, Ids).

last_id(L, Id) :- last(L, _-Id).

/* ===================================================================
   5. LAS CUATRO PREGUNTAS
   =================================================================== */

%  5.1 ¿Quién pudo estar en el módulo M entre D y H?
quien_pudo_estar(Snap, M, D, H, resp(R, Ids, Razon, Detalle)) :-
    findall(Det, ( persona(P, _, _), clasificar(Snap, P, [], M, D, H, Det) ), Detalle),
    resumen(Detalle, R, Ids),
    nombres_con(Detalle, posible, Pos),
    nombres_con(Detalle, no_se_puede_saber, NS),
    texto(Razon, "posible: ~w; no se puede saber: ~w", [Pos, NS]).

%  5.2 ¿Dónde pudo estar la persona P a la hora T?
donde_pudo_estar(Snap, P, T, resp(R, Ids, Razon, Detalle)) :-
    findall(Det,
            ( modulo(M, _),
              clasificar(Snap, P, [], M, T, T, det(_, RM, IdsM, RazM)),
              Det = det(M, RM, IdsM, RazM) ),
            Detalle),
    resumen(Detalle, R, Ids),
    findall(M, ( member(det(M, RM, _, _), Detalle), RM \== imposible ), NoDescartados),
    texto(Razon, "módulos no descartados por la evidencia: ~w", [NoDescartados]).

%  5.3 ¿Era posible el recorrido? Paradas = [parada(Modulo, T), ...]
recorrido_posible(Snap, P, Paradas0, resp(R, Ids, Razon, Detalle)) :-
    sort(2, @=<, Paradas0, Paradas),
    findall(Det,
            ( member(parada(M, T), Paradas),
              clasificar(Snap, P, [], M, T, T, det(_, RM, IdsM, RazM)),
              seg_a_hora(T, HT), format(atom(K), "~w a las ~w", [M, HT]),
              Det = det(K, RM, IdsM, RazM) ),
            DetParadas),
    findall(Det, ( tramo(Snap, P, Paradas, Det) ), DetTramos),
    append(DetParadas, DetTramos, Detalle),
    findall(I, ( member(det(_, _, Is, _), Detalle), member(I, Is) ), Ids0),
    sort(Ids0, Ids),
    (   member(det(K, imposible, _, Rz), Detalle)
    ->  R = imposible, texto(Razon, "falla en ~w: ~w", [K, Rz])
    ;   R = posible,
        texto(Razon, "cada tramo cabe en el tiempo y ninguna parada contradice la evidencia", [])
    ).

tramo(Snap, P, Paradas, det(K, R, [], Razon)) :-
    append(_, [parada(M1, T1), parada(M2, T2)|_], Paradas),
    format(atom(K), "tramo ~w -> ~w", [M1, M2]),
    llaves(Snap, P, T1, Ll),
    apagon_en(Snap, T1, T2, Ap),
    Disp is T2 - T1,
    (   tiempo_minimo(M1, M2, Ll, Ap, S)
    ->  (   S =< Disp
        ->  R = posible, texto(Razon, "necesita ~w s y tiene ~w s", [S, Disp])
        ;   R = imposible, texto(Razon, "necesita ~w s y solo tiene ~w s", [S, Disp])
        )
    ;   R = imposible, texto(Razon, "no tiene acceso a ninguna ruta entre ~w y ~w", [M1, M2])
    ).

%  5.4 ¿Quién pudo usar la tarjeta C a la hora T?
quien_pudo_usar_tarjeta(Snap, C, T, resp(R, Ids, Razon, Detalle)) :-
    (   uso_tarjeta(Snap, C, T, IdUso, Pu, De)
    ->  tarjeta(C, Duenio),
        (   perdida(Snap, C, Desde, IdPerd), Desde =< T
        ->  Perdida = si(IdPerd) ; Perdida = no ),
        findall(Det, ( persona(X, _, _),
                       candidato(Snap, C, X, Duenio, Perdida, IdUso, De, T, Det) ),
                Detalle),
        resumen(Detalle, R, Ids0),
        sort([IdUso|Ids0], Ids),
        nombres_con(Detalle, posible, Pos),
        texto(Razon, "uso en ~w desde ~w; pudieron usarla: ~w", [Pu, De, Pos])
    ;   R = no_se_puede_saber, Ids = [], Detalle = [],
        seg_a_hora(T, HT),
        texto(Razon, "no hay registro de uso de la tarjeta ~w cerca de las ~w", [C, HT])
    ).

%  Registro de uso de esa tarjeta a menos de un minuto de T.
uso_tarjeta(Snap, C, T, Id, Pu, De) :-
    evento(Snap, E), usable(E),
    E = ev(Id, _, acceso_tarjeta, tarjeta(C), acceso(Pu, De, _, _), t(Tc, _), _, _),
    abs(Tc - T) =< 60, !.

%  El dueño, si la tarjeta NO estaba perdida: evidencia directa.
candidato(_, _, X, X, no, IdUso, _, _, det(X, posible, [IdUso], Rz)) :- !,
    texto(Rz, "es el dueño de la tarjeta y no hay reporte de pérdida", []).
%  Cualquier persona (incluido el dueño si la perdió) que pudiera estar
%  en el módulo de origen de la puerta llevando esa tarjeta.
candidato(Snap, C, X, Duenio, Perdida, _, De, T, det(X, R, Ids, Rz)) :-
    clasificar(Snap, X, [C], De, T, T, det(_, R0, Ids0, Rz0)),
    (   Perdida = si(IdP)
    ->  sort([IdP|Ids0], Ids), R = R0,
        (   X == Duenio
        ->  texto(Rz, "~w (reportó la tarjeta perdida: solo si la había recuperado)", [Rz0])
        ;   texto(Rz, "~w (la tarjeta estaba perdida: pudo tenerla cualquiera)", [Rz0])
        )
    ;   Ids = Ids0,
        % Sin reporte de pérdida, otra persona solo pudo usarla si se la
        % prestaron: no hay evidencia a favor, así que como mucho
        % "no se puede saber".
        ( R0 == posible -> R = no_se_puede_saber ; R = R0 ),
        texto(Rz, "~w (la tarjeta es de ~w y no hay evidencia de que la tuviera)", [Rz0, Duenio])
    ).

/* ===================================================================
   6. PREGUNTAS CON NOMBRES TAL COMO LOS ESCRIBE EL INVESTIGADOR
   responder(+Snap, +Pregunta, -Resp)
     quien_pudo_estar(Modulo, Desde, Hasta)
     donde_pudo_estar(TextoPersona, Hora)
     recorrido_posible(TextoPersona, [parada(Modulo, Hora), ...])
     quien_pudo_usar_tarjeta(Tarjeta, Hora)
   Las horas pueden ser segundos o texto ("01:50").
   Si la persona es un alias ambiguo ("doc"), se responde por cada
   candidato; si los resultados no coinciden, no se puede saber.
   =================================================================== */
responder(Snap, quien_pudo_estar(M, D0, H0), Resp) :- !,
    seg(D0, D), seg(H0, H),
    quien_pudo_estar(Snap, M, D, H, Resp).
responder(Snap, quien_pudo_usar_tarjeta(C, T0), Resp) :- !,
    seg(T0, T),
    quien_pudo_usar_tarjeta(Snap, C, T, Resp).
responder(Snap, donde_pudo_estar(Texto, T0), Resp) :- !,
    seg(T0, T),
    por_candidato(Texto, [P, R]>>donde_pudo_estar(Snap, P, T, R), Resp).
responder(Snap, recorrido_posible(Texto, Paradas0), Resp) :- !,
    maplist([parada(M, X), parada(M, S)]>>seg(X, S), Paradas0, Paradas),
    por_candidato(Texto, [P, R]>>recorrido_posible(Snap, P, Paradas, R), Resp).
responder(_, Pregunta, resp(no_se_puede_saber, [], Razon, [])) :-
    texto(Razon, "pregunta no reconocida: ~q", [Pregunta]).

por_candidato(Texto, Meta, Resp) :-
    resolver_persona(Texto, Cands),
    (   Cands == []
    ->  texto(Rz, "no se reconoce a la persona '~w'", [Texto]),
        Resp = resp(no_se_puede_saber, [], Rz, [])
    ;   Cands = [P]
    ->  call(Meta, P, Resp)
    ;   findall(det(P, R, Ids, Rz),
                ( member(P, Cands), call(Meta, P, resp(R, Ids, Rz, _)) ),
                Detalle),
        findall(R, member(det(_, R, _, _), Detalle), Rs0), sort(Rs0, Rs),
        findall(I, ( member(det(_, _, Is, _), Detalle), member(I, Is) ), Ids0),
        sort(Ids0, Ids),
        (   Rs = [Unico]
        ->  R = Unico,
            texto(Rz, "'~w' es ambiguo (~w), pero la respuesta es la misma para todos", [Texto, Cands])
        ;   R = no_se_puede_saber,
            texto(Rz, "'~w' es ambiguo (~w) y la respuesta depende de quién sea", [Texto, Cands])
        ),
        Resp = resp(R, Ids, Rz, Detalle)
    ).

/* ===================================================================
   7. AYUDAS
   =================================================================== */

%  Resultado global: posible si alguno es posible; si no, no se puede
%  saber si alguno lo es; si no, imposible. Se citan las evidencias de
%  los detalles que llevaron a ese resultado.
resumen(Detalle, R, Ids) :-
    (   memberchk(det(_, posible, _, _), Detalle)           -> R = posible
    ;   memberchk(det(_, no_se_puede_saber, _, _), Detalle) -> R = no_se_puede_saber
    ;   R = imposible
    ),
    findall(I, ( member(det(_, R, Is, _), Detalle), member(I, Is) ), Ids0),
    sort(Ids0, Ids).

nombres_con(Detalle, R, Nombres) :-
    findall(N, member(det(N, R, _, _), Detalle), Nombres).

seg(X, S) :- number(X), !, S = X.
seg(X, S) :- hora_a_seg(X, S).

texto(S, Formato, Args) :- format(string(S), Formato, Args).
