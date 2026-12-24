--------------------------- MODULE BbswarmBoards ---------------------------
(* Board membership, visibility, private/DM boards, BL2, BL3 (sealed), CTB3,
   RE1, I6, BK, SB3, and EP1 board cleanup (M2 / H7).
   Safety only; uses SYMMETRY strictly on Workers = {w1, w2} with symmetric Init.
*)
EXTENDS Naturals, FiniteSets, TLC

CONSTANTS
  coord,
  ctrl,
  user,
  Workers,        \* Symmetry set {w1, w2}
  MAIN_TAG,
  CTRL_TAG,
  TOPIC_TAG,
  MAX_POSTS,
  MUTANT_NO_BL2_CANCEL,   \* Mutant (d): no BL2 cancel on leave/remove/privatize
  MUTANT_BL3_SEALED_LEAK  \* Mutant (s): answerer reads sibling Answer on open sealed Request

SymWorkers == Permutations(Workers)

Managers == {coord, ctrl, user}
Members == Managers \cup Workers
BoardMembersPool == {coord} \cup Workers
MAIN == {MAIN_TAG}
CTRL_BOARD == {CTRL_TAG}
TOPIC == {TOPIC_TAG}
DMBoards == { s \in SUBSET BoardMembersPool : Cardinality(s) = 2 }
NamedBoards == {MAIN, CTRL_BOARD, TOPIC}
Boards == NamedBoards \cup DMBoards
PostIds == 1..MAX_POSTS

IsManager(m) == m \in Managers

VARIABLES
  ended,          \* SUBSET Workers: ended ephemeral workers (EP1)
  topicCreator,   \* \in Workers: symmetric creator of TOPIC (BK, L2)
  bMembers,       \* [Boards -> SUBSET BoardMembersPool]
  bOpen,          \* [Boards -> BOOLEAN]
  bPrivate,       \* [Boards -> BOOLEAN]
  bStale,         \* [Boards -> SUBSET BoardMembersPool]
  nextPost,       \* 1..(MAX_POSTS + 1)
  pKind,          \* [PostIds -> {"none", "note", "req", "ans", "reply"}]
  pAuthor,        \* [PostIds -> Members]
  pBoard,         \* [PostIds -> Boards]
  pAlso,          \* [PostIds -> SUBSET Boards]
  pRe,            \* [PostIds -> 0..MAX_POSTS]
  pRefs,          \* [PostIds -> SUBSET PostIds] (structured refs: number[], M3/CTB3)
  pUntil,         \* [PostIds -> {"all", "any"}]
  pSealed,        \* [PostIds -> BOOLEAN] (BL3)
  pCands,         \* [PostIds -> SUBSET Members] (remaining AO4 candidates)
  pShares,        \* [PostIds -> [Members -> {"none", "open", "answered", "declined", "cancelled"}]]
  \* Safety violation detectors for action-level properties
  badNonStaleRemoval,
  badSealedRead,
  badRE1Delivery,
  badCTB3Grant

vars == <<
  ended, topicCreator, bMembers, bOpen, bPrivate, bStale, nextPost,
  pKind, pAuthor, pBoard, pAlso, pRe, pRefs, pUntil, pSealed, pCands, pShares,
  badNonStaleRemoval, badSealedRead, badRE1Delivery, badCTB3Grant
>>

IsLive(m) == m \notin ended

CanReadBoard(m, b) ==
  ~bPrivate[b] \/ IsManager(m) \/ m \in bMembers[b]

CanPostBoard(m, b) ==
  IsLive(m) /\ CanReadBoard(m, b)

HasOpenShare(r) ==
  /\ r \in PostIds
  /\ pKind[r] = "req"
  /\ \E x \in Members: pShares[r][x] = "open"

\* Root Request of an Answer or reply chain (up to depth 2 in small MAX_POSTS model).
RootReqOf(p) ==
  IF p \notin PostIds \/ pKind[p] = "none" THEN 0
  ELSE IF pKind[p] = "ans" THEN pRe[p]
  ELSE IF pKind[p] = "reply" /\ pRe[p] \in PostIds THEN
    IF pKind[pRe[p]] = "req" THEN pRe[p]
    ELSE IF pKind[pRe[p]] = "ans" THEN pRe[pRe[p]]
    ELSE 0
  ELSE 0

IsAnswererOf(m, r) ==
  r \in PostIds /\ pKind[r] = "req" /\ pShares[r][m] \in {"open", "answered", "declined"}

\* BL3: While an until:all sealed Request has any open share, Answers to it and
\* answerer-authored replies descending from it are hidden from all other answerers
\* (even if an answerer is a Manager).
HiddenBySealed(m, p) ==
  LET r == RootReqOf(p)
  IN /\ r /= 0
     /\ pSealed[r]
     /\ HasOpenShare(r)
     /\ IsAnswererOf(m, r)
     /\ pAuthor[p] /= m
     /\ (pKind[p] = "ans" \/ IsAnswererOf(pAuthor[p], r))

\* Structured CTB3 grant: only via structured refs field on a Request where m actually holds/held a share.
HasCTB3Grant(m, p) ==
  \E r \in PostIds:
    /\ r < nextPost
    /\ pKind[r] = "req"
    /\ p \in pRefs[r]
    /\ pShares[r][m] /= "none"

\* Answers to m's own Request always reach m even if m lost access to the board (BL2/RE1).
IsAnswerToOwnReq(m, p) ==
  /\ p \in PostIds
  /\ pKind[p] = "ans"
  /\ pRe[p] \in PostIds
  /\ pAuthor[pRe[p]] = m

\* Effective read access to post p (with mutant (s) toggle for BL3).
CanReadPostEffective(m, p) ==
  /\ p \in PostIds
  /\ p < nextPost
  /\ pKind[p] /= "none"
  /\ (MUTANT_BL3_SEALED_LEAK \/ ~HiddenBySealed(m, p))
  /\ ( \/ IsManager(m)
       \/ \E b \in ({pBoard[p]} \cup pAlso[p]): CanReadBoard(m, b)
       \/ HasCTB3Grant(m, p)
       \/ IsAnswerToOwnReq(m, p) )

\* Spec-required read access (true protocol rule, without mutant).
CanReadPostSpec(m, p) ==
  /\ p \in PostIds
  /\ p < nextPost
  /\ pKind[p] /= "none"
  /\ ~HiddenBySealed(m, p)
  /\ ( \/ IsManager(m)
       \/ \E b \in ({pBoard[p]} \cup pAlso[p]): CanReadBoard(m, b)
       \/ HasCTB3Grant(m, p)
       \/ IsAnswerToOwnReq(m, p) )

\* Helper: apply BL2 cancellation to all open shares on board b for members in lostSet
\* who can no longer post on b (with AO4 pass-on for until:any).
ApplyBL2Cancel(b, lostSet, nextMembers, nextPrivate) ==
  LET canPostAfter(x) ==
        IsLive(x) /\ (~nextPrivate \/ IsManager(x) \/ x \in nextMembers)
      newShares ==
        [p \in PostIds |->
          IF p < nextPost /\ pKind[p] = "req" /\ pBoard[p] = b THEN
            IF pUntil[p] = "all" THEN
              [m \in Members |->
                IF pShares[p][m] = "open" /\ m \in lostSet /\ ~canPostAfter(m)
                THEN "cancelled"
                ELSE pShares[p][m]]
            ELSE \* until: any -> pass share to next eligible candidate if current holder lost access
              IF \E h \in lostSet: pShares[p][h] = "open" /\ ~canPostAfter(h) THEN
                LET holder == CHOOSE h \in lostSet: pShares[p][h] = "open" /\ ~canPostAfter(h)
                    elig == {c \in pCands[p] : canPostAfter(c)}
                IN IF elig /= {} THEN
                     LET nxt == CHOOSE c \in elig: TRUE
                     IN [pShares[p] EXCEPT ![holder] = "cancelled", ![nxt] = "open"]
                   ELSE [pShares[p] EXCEPT ![holder] = "cancelled"]
              ELSE pShares[p]
          ELSE pShares[p]]
      newCands ==
        [p \in PostIds |->
          IF p < nextPost /\ pKind[p] = "req" /\ pBoard[p] = b /\ pUntil[p] = "any" THEN
            IF \E h \in lostSet: pShares[p][h] = "open" /\ ~canPostAfter(h) THEN
              LET elig == {c \in pCands[p] : canPostAfter(c)}
              IN IF elig /= {} THEN pCands[p] \ {CHOOSE c \in elig: TRUE}
                 ELSE pCands[p]
            ELSE pCands[p]
          ELSE pCands[p]]
  IN [shares |-> newShares, cands |-> newCands]

Init ==
  /\ ended = {}
  /\ topicCreator \in Workers   \* Symmetric over Workers = {w1, w2}
  /\ bMembers = [b \in Boards |->
       IF b = MAIN THEN BoardMembersPool
       ELSE IF b = CTRL_BOARD THEN {coord}
       ELSE IF b = TOPIC THEN {topicCreator}
       ELSE b]  \* DM board's members are its exact two members
  /\ bOpen = [b \in Boards |-> (b = MAIN)]
  /\ bPrivate = [b \in Boards |-> (b \in DMBoards)]
  /\ bStale = [b \in Boards |-> {}]
  /\ nextPost = 1
  /\ pKind = [p \in PostIds |-> "none"]
  /\ pAuthor = [p \in PostIds |-> coord]
  /\ pBoard = [p \in PostIds |-> MAIN]
  /\ pAlso = [p \in PostIds |-> {}]
  /\ pRe = [p \in PostIds |-> 0]
  /\ pRefs = [p \in PostIds |-> {}]
  /\ pUntil = [p \in PostIds |-> "all"]
  /\ pSealed = [p \in PostIds |-> FALSE]
  /\ pCands = [p \in PostIds |-> {}]
  /\ pShares = [p \in PostIds |-> [m \in Members |-> "none"]]
  /\ badNonStaleRemoval = FALSE
  /\ badSealedRead = FALSE
  /\ badRE1Delivery = FALSE
  /\ badCTB3Grant = FALSE

\* ---- Board membership & flag operations (I6, BK, SB3, BL2, DP1) ----

MarkStale(b, m) ==
  /\ b \in {MAIN, TOPIC}
  /\ m \in bMembers[b]
  /\ m \notin bStale[b]
  /\ Cardinality(bStale[MAIN]) + Cardinality(bStale[TOPIC]) < 1
  /\ bStale' = [bStale EXCEPT ![b] = @ \cup {m}]
  /\ UNCHANGED <<ended, topicCreator, bMembers, bOpen, bPrivate, nextPost,
                 pKind, pAuthor, pBoard, pAlso, pRe, pRefs, pUntil, pSealed, pCands, pShares,
                 badNonStaleRemoval, badSealedRead, badRE1Delivery, badCTB3Grant>>

JoinBoard(m, b) ==
  /\ m \in BoardMembersPool
  /\ IsLive(m)
  /\ b \in {MAIN, TOPIC}
  /\ m \notin bMembers[b]
  /\ \/ b = MAIN
     \/ (~bPrivate[b] /\ (bOpen[b] \/ bMembers[b] = {} \/ IsManager(m)))
     \/ (bPrivate[b] /\ IsManager(m))
  /\ bMembers' = [bMembers EXCEPT ![b] = @ \cup {m}]
  /\ UNCHANGED <<ended, topicCreator, bOpen, bPrivate, bStale, nextPost,
                 pKind, pAuthor, pBoard, pAlso, pRe, pRefs, pUntil, pSealed, pCands, pShares,
                 badNonStaleRemoval, badSealedRead, badRE1Delivery, badCTB3Grant>>

AddMember(actor, target, b) ==
  /\ IsLive(actor)
  /\ target \in BoardMembersPool
  /\ IsLive(target)
  /\ b \in {MAIN, TOPIC}
  /\ target \notin bMembers[b]
  /\ (b = MAIN \/ IsManager(actor) \/ actor \in bMembers[b])
  /\ bMembers' = [bMembers EXCEPT ![b] = @ \cup {target}]
  /\ UNCHANGED <<ended, topicCreator, bOpen, bPrivate, bStale, nextPost,
                 pKind, pAuthor, pBoard, pAlso, pRe, pRefs, pUntil, pSealed, pCands, pShares,
                 badNonStaleRemoval, badSealedRead, badRE1Delivery, badCTB3Grant>>

LeaveBoard(m, b) ==
  /\ b = TOPIC
  /\ m \in bMembers[b]
  /\ LET nextM == bMembers[b] \ {m}
         res == ApplyBL2Cancel(b, {m}, nextM, bPrivate[b])
     IN /\ bMembers' = [bMembers EXCEPT ![b] = nextM]
        /\ bStale' = [bStale EXCEPT ![b] = @ \ {m}]
        /\ IF bPrivate[b] /\ ~IsManager(m) /\ ~MUTANT_NO_BL2_CANCEL
           THEN /\ pShares' = res.shares
                /\ pCands' = res.cands
           ELSE UNCHANGED <<pShares, pCands>>
  /\ UNCHANGED <<ended, topicCreator, bOpen, bPrivate, nextPost,
                 pKind, pAuthor, pBoard, pAlso, pRe, pRefs, pUntil, pSealed,
                 badNonStaleRemoval, badSealedRead, badRE1Delivery, badCTB3Grant>>

RemoveMember(actor, target, b) ==
  /\ IsLive(actor)
  /\ b \in {MAIN, TOPIC}
  /\ target \in bMembers[b]
  /\ LET isStale == target \in bStale[b]
         creatorWithAccess == (b = TOPIC /\ actor = topicCreator /\ CanReadBoard(actor, b))
         allowed ==
           IF isStale
           THEN (IsManager(actor) \/ actor \in bMembers[b])
           ELSE (IsManager(actor) \/ creatorWithAccess)
         nextM == bMembers[b] \ {target}
         res == ApplyBL2Cancel(b, {target}, nextM, bPrivate[b])
     IN /\ allowed
        /\ badNonStaleRemoval' = (badNonStaleRemoval \/ (~isStale /\ ~IsManager(actor) /\ ~creatorWithAccess))
        /\ bMembers' = [bMembers EXCEPT ![b] = nextM]
        /\ bStale' = [bStale EXCEPT ![b] = @ \ {target}]
        /\ IF bPrivate[b] /\ ~IsManager(target) /\ ~MUTANT_NO_BL2_CANCEL
           THEN /\ pShares' = res.shares
                /\ pCands' = res.cands
           ELSE UNCHANGED <<pShares, pCands>>
  /\ UNCHANGED <<ended, topicCreator, bOpen, bPrivate, nextPost,
                 pKind, pAuthor, pBoard, pAlso, pRe, pRefs, pUntil, pSealed,
                 badSealedRead, badRE1Delivery, badCTB3Grant>>

ToggleOpen(actor, b) ==
  /\ IsLive(actor)
  /\ b = TOPIC
  /\ ~bPrivate[b]
  /\ (IsManager(actor) \/ actor \in bMembers[b])
  /\ bOpen' = [bOpen EXCEPT ![b] = ~@]
  /\ UNCHANGED <<ended, topicCreator, bMembers, bPrivate, bStale, nextPost,
                 pKind, pAuthor, pBoard, pAlso, pRe, pRefs, pUntil, pSealed, pCands, pShares,
                 badNonStaleRemoval, badSealedRead, badRE1Delivery, badCTB3Grant>>

TogglePrivate(actor, b) ==
  /\ IsLive(actor)
  /\ b \in ({TOPIC} \cup DMBoards)
  /\ (IsManager(actor) \/ actor \in bMembers[b])
  /\ (b \in DMBoards /\ bPrivate[b] => Cardinality({d \in DMBoards : ~bPrivate[d]}) = 0)
  /\ LET nextPriv == ~bPrivate[b]
         lost == {m \in Members : ~IsManager(m) /\ m \notin bMembers[b]}
         res == ApplyBL2Cancel(b, lost, bMembers[b], nextPriv)
     IN /\ bPrivate' = [bPrivate EXCEPT ![b] = nextPriv]
        /\ bOpen' = [bOpen EXCEPT ![b] = IF nextPriv THEN FALSE ELSE @]
        /\ IF nextPriv /\ ~MUTANT_NO_BL2_CANCEL
           THEN /\ pShares' = res.shares
                /\ pCands' = res.cands
           ELSE UNCHANGED <<pShares, pCands>>
  /\ UNCHANGED <<ended, topicCreator, bMembers, bStale, nextPost,
                 pKind, pAuthor, pBoard, pAlso, pRe, pRefs, pUntil, pSealed,
                 badNonStaleRemoval, badSealedRead, badRE1Delivery, badCTB3Grant>>

\* ---- Posting Requests (direct or @board), Answers, Replies, Observation ----

PostRequest(actor, b, until, sealed, useBoardPing, directTargets, refs) ==
  /\ nextPost <= MAX_POSTS
  /\ CanPostBoard(actor, b)
  /\ (sealed => until = "all")  \* BL3: rejected on until:any
  /\ (useBoardPing /\ b = MAIN => IsManager(actor))  \* Gm1
  /\ \A r \in refs: r < nextPost /\ pKind[r] /= "none" /\ CanReadPostSpec(actor, r)
  /\ LET rawTargets ==
           IF useBoardPing
           THEN (bMembers[b] \ (ended \cup {actor}))  \* H3: @board excludes ended & author
           ELSE directTargets
         validTargets ==
           /\ rawTargets /= {}
           /\ actor \notin rawTargets
           /\ \A t \in rawTargets: IsLive(t) /\ t /= ctrl /\ CanPostBoard(t, b)
     IN /\ validTargets
        /\ LET p == nextPost
               chosen == IF until = "any" THEN CHOOSE t \in rawTargets: TRUE ELSE coord
               sharesForP ==
                 IF until = "all"
                 THEN [m \in Members |-> IF m \in rawTargets THEN "open" ELSE "none"]
                 ELSE [m \in Members |-> IF m = chosen THEN "open" ELSE "none"]
               candsForP ==
                 IF until = "any" THEN rawTargets \ {chosen} ELSE {}
           IN /\ nextPost' = nextPost + 1
              /\ pKind' = [pKind EXCEPT ![p] = "req"]
              /\ pAuthor' = [pAuthor EXCEPT ![p] = actor]
              /\ pBoard' = [pBoard EXCEPT ![p] = b]
              /\ pAlso' = [pAlso EXCEPT ![p] = {}]
              /\ pRe' = [pRe EXCEPT ![p] = 0]
              /\ pRefs' = [pRefs EXCEPT ![p] = refs]
              /\ pUntil' = [pUntil EXCEPT ![p] = until]
              /\ pSealed' = [pSealed EXCEPT ![p] = sealed]
              /\ pCands' = [pCands EXCEPT ![p] = candsForP]
              /\ pShares' = [pShares EXCEPT ![p] = sharesForP]
              /\ bStale' = [bStale EXCEPT ![b] = @ \ {actor}]
  /\ UNCHANGED <<ended, topicCreator, bMembers, bOpen, bPrivate,
                 badNonStaleRemoval, badSealedRead, badRE1Delivery, badCTB3Grant>>

PostAnswer(actor, r, alsoBoard) ==
  /\ nextPost <= MAX_POSTS
  /\ r < nextPost
  /\ pKind[r] = "req"
  /\ pShares[r][actor] = "open"
  /\ CanPostBoard(actor, pBoard[r])
  /\ (alsoBoard = {} \/ (\E ab \in alsoBoard: CanPostBoard(actor, ab)))
  /\ LET p == nextPost
         b == pBoard[r]
     IN /\ nextPost' = nextPost + 1
        /\ pKind' = [pKind EXCEPT ![p] = "ans"]
        /\ pAuthor' = [pAuthor EXCEPT ![p] = actor]
        /\ pBoard' = [pBoard EXCEPT ![p] = b]  \* RB4a: Answer lives on Request's board
        /\ pAlso' = [pAlso EXCEPT ![p] = alsoBoard]
        /\ pRe' = [pRe EXCEPT ![p] = r]
        /\ pRefs' = [pRefs EXCEPT ![p] = {}]
        /\ pUntil' = [pUntil EXCEPT ![p] = "all"]
        /\ pSealed' = [pSealed EXCEPT ![p] = FALSE]
        /\ pCands' = [pCands EXCEPT ![p] = {}]
        /\ pShares' = [pShares EXCEPT ![r][actor] = "answered"]
        /\ bStale' = [bStale EXCEPT ![b] = @ \ {actor}]
  /\ UNCHANGED <<ended, topicCreator, bMembers, bOpen, bPrivate,
                 badNonStaleRemoval, badSealedRead, badRE1Delivery, badCTB3Grant>>

PostReply(actor, q) ==
  /\ nextPost <= MAX_POSTS
  /\ q < nextPost
  /\ pKind[q] \in {"req", "ans", "note"}
  /\ CanReadPostSpec(actor, q)
  /\ CanPostBoard(actor, pBoard[q])
  /\ LET p == nextPost
         b == pBoard[q]
     IN /\ nextPost' = nextPost + 1
        /\ pKind' = [pKind EXCEPT ![p] = "reply"]
        /\ pAuthor' = [pAuthor EXCEPT ![p] = actor]
        /\ pBoard' = [pBoard EXCEPT ![p] = b]  \* RB4a
        /\ pAlso' = [pAlso EXCEPT ![p] = {}]
        /\ pRe' = [pRe EXCEPT ![p] = q]
        /\ pRefs' = [pRefs EXCEPT ![p] = {}]
        /\ pUntil' = [pUntil EXCEPT ![p] = "all"]
        /\ pSealed' = [pSealed EXCEPT ![p] = FALSE]
        /\ pCands' = [pCands EXCEPT ![p] = {}]
        /\ bStale' = [bStale EXCEPT ![b] = @ \ {actor}]
  /\ UNCHANGED <<ended, topicCreator, bMembers, bOpen, bPrivate, pShares,
                 badNonStaleRemoval, badSealedRead, badRE1Delivery, badCTB3Grant>>

\* Member reads post p (checks BL3 sealed isolation & CTB3/BL2/RE1).
ReadPost(m, p) ==
  /\ IsLive(m)
  /\ CanReadPostEffective(m, p)
  /\ badSealedRead' = (badSealedRead \/ HiddenBySealed(m, p))
  /\ badRE1Delivery' =
       (badRE1Delivery \/ (pKind[p] = "reply" /\ pAuthor[pRe[p]] = m /\ ~CanReadPostSpec(m, p)))
  /\ badCTB3Grant' =
       (badCTB3Grant \/ (~CanReadPostSpec(m, p) /\ ~HiddenBySealed(m, p)))
  /\ UNCHANGED <<ended, topicCreator, bMembers, bOpen, bPrivate, bStale, nextPost,
                 pKind, pAuthor, pBoard, pAlso, pRe, pRefs, pUntil, pSealed, pCands, pShares,
                 badNonStaleRemoval>>

\* EP1: ephemeral worker with no open shares and no open sent Requests ends and leaves non-DM boards.
EndWorker(m) ==
  /\ m \in Workers
  /\ IsLive(m)
  /\ \A p \in PostIds: p < nextPost => pShares[p][m] /= "open"
  /\ \A p \in PostIds: (p < nextPost /\ pKind[p] = "req" /\ pAuthor[p] = m) => ~HasOpenShare(p)
  /\ ended' = ended \cup {m}
  /\ bMembers' = [b \in Boards |-> IF b \in NamedBoards THEN bMembers[b] \ {m} ELSE bMembers[b]]
  /\ bStale' = [b \in Boards |-> IF b \in NamedBoards THEN bStale[b] \ {m} ELSE bStale[b]]
  /\ UNCHANGED <<topicCreator, bOpen, bPrivate, nextPost,
                 pKind, pAuthor, pBoard, pAlso, pRe, pRefs, pUntil, pSealed, pCands, pShares,
                 badNonStaleRemoval, badSealedRead, badRE1Delivery, badCTB3Grant>>

Next ==
  \/ \E b \in {MAIN, TOPIC}, m \in BoardMembersPool: MarkStale(b, m)
  \/ \E m \in BoardMembersPool, b \in {MAIN, TOPIC}: JoinBoard(m, b)
  \/ \E a \in Members, t \in BoardMembersPool, b \in {MAIN, TOPIC}: AddMember(a, t, b)
  \/ \E m \in BoardMembersPool: LeaveBoard(m, TOPIC)
  \/ \E a \in Members, t \in BoardMembersPool, b \in {MAIN, TOPIC}: RemoveMember(a, t, b)
  \/ \E a \in Members: ToggleOpen(a, TOPIC)
  \/ \E a \in Members, b \in ({TOPIC} \cup DMBoards): TogglePrivate(a, b)
  \/ \E a \in ({coord} \cup Workers), b \in Boards, until \in {"all", "any"}, sealed \in {FALSE, TRUE} :
       /\ nextPost = 1
       /\ (sealed => until = "all")
       /\ \/ PostRequest(a, b, until, sealed, TRUE, {}, {})
          \/ \E tgts \in ({{coord}} \cup {{w} : w \in Workers} \cup {Workers}):
               PostRequest(a, b, until, sealed, FALSE, tgts, {})
  \/ \E until \in {"all", "any"}, tgts \in ({{w} : w \in Workers} \cup {Workers}) :
       /\ nextPost = 2
       /\ bPrivate[pBoard[1]]
       /\ PostRequest(ctrl, MAIN, until, FALSE, FALSE, tgts, {1})
  \/ \E a \in Members, r \in PostIds, ab \in {{}, {MAIN}}:
       PostAnswer(a, r, ab)
  \/ \E a \in Members, q \in PostIds: PostReply(a, q)
  \/ \E m \in Members, p \in PostIds: ReadPost(m, p)
  \/ \E m \in Workers: EndWorker(m)

Spec == Init /\ [][Next]_vars

\* ---- Safety Invariants ----

\* BL2: No member ever owes an open share on a board it cannot currently post on.
InvNoOpenShareWithoutPostRight ==
  \A p \in PostIds: p < nextPost /\ pKind[p] = "req" =>
    \A m \in Members: pShares[p][m] = "open" => CanPostBoard(m, pBoard[p])

\* BL3: No answerer ever reads another answerer's Answer/reply while a sealed Request is still open.
InvSealedAnswersHidden ==
  /\ ~badSealedRead
  /\ \A p \in PostIds, m \in Members:
       (p < nextPost /\ HiddenBySealed(m, p)) => ~CanReadPostEffective(m, p)

InvMainNeverPrivateOrLocked == ~bPrivate[MAIN] /\ bOpen[MAIN]

InvPrivateAlwaysInviteOnly == \A b \in Boards: bPrivate[b] => ~bOpen[b]

InvDMMembersFixed == \A b \in DMBoards: bMembers[b] = b /\ ~bOpen[b]

InvUserAndCtrlNeverOnBoards == \A b \in Boards: user \notin bMembers[b] /\ ctrl \notin bMembers[b]

InvEndedLeftNonDMBoardsAndOwesNothing ==
  \A m \in ended:
    /\ \A b \in NamedBoards: m \notin bMembers[b]
    /\ \A p \in PostIds: p < nextPost => pShares[p][m] /= "open"

InvUntilAnyAtMostOneOpen ==
  \A p \in PostIds: (p < nextPost /\ pKind[p] = "req" /\ pUntil[p] = "any") =>
    Cardinality({m \in Members : pShares[p][m] = "open"}) <= 1

InvNoSelfOrCtrlShare ==
  \A p \in PostIds: (p < nextPost /\ pKind[p] = "req") =>
    pShares[p][pAuthor[p]] = "none" /\ pShares[p][ctrl] = "none"

InvActionGuards ==
  ~badNonStaleRemoval /\ ~badRE1Delivery /\ ~badCTB3Grant

=============================================================================
