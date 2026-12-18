; RUN: opt --cangjie-pipeline -mtriple=x86_64-unknown-linux-gnu -passes='cj-specific-opt<O2>' -verify-each -S %s | FileCheck %s
; RUN: opt --cangjie-pipeline -mtriple=x86_64-unknown-linux-gnu -passes='cj-specific-opt<O2>,place-safepoints,verify' -S %s | FileCheck %s --check-prefix=POLL

; "cj_fast_call" makes PlaceSafepoints skip the function entirely, so it may
; only be added to functions without cycles. An irreducible cycle has no
; natural loop and must still block the attribute.

; Without "cj_fast_call", PlaceSafepoints adds an entry poll. It still places
; no backedge poll inside an irreducible cycle, because it only handles
; LoopInfo loops.

; Each function has its own tag, so it gets its own attribute group. A group
; that is checked without "cj_fast_call" shows the attribute was not added.
; CHECK-DAG: attributes #{{[0-9]+}} = { "cj_fast_call" "tag-straight" }
; CHECK-DAG: attributes #{{[0-9]+}} = { "cj_fast_call" "tag-dead-cycle" }
; CHECK-DAG: attributes #{{[0-9]+}} = { "tag-natural" }
; CHECK-DAG: attributes #{{[0-9]+}} = { "tag-self-loop" }
; CHECK-DAG: attributes #{{[0-9]+}} = { "tag-irreducible" }
; CHECK-DAG: attributes #{{[0-9]+}} = { "tag-irreducible-nested" }

; Straight-line control flow: still marked.
; POLL-LABEL: define void @straight(
; POLL-NOT: call void @CJ_MCC_Poll()
; POLL-LABEL: define void @dead_cycle(
define void @straight(i1 %c) #0 gc "cangjie" {
entry:
  br i1 %c, label %a, label %b
a:
  br label %exit
b:
  br label %exit
exit:
  ret void
}

; A cycle that cannot be reached never runs: still marked.
define void @dead_cycle() #1 gc "cangjie" {
entry:
  ret void
dead.a:
  br label %dead.b
dead.b:
  br label %dead.a
}

; Natural loop: not marked.
define void @natural(i32 %n) #2 gc "cangjie" {
entry:
  br label %loop
loop:
  %i = phi i32 [ 0, %entry ], [ %i.next, %loop ]
  %i.next = add i32 %i, 1
  %done = icmp eq i32 %i.next, %n
  br i1 %done, label %exit, label %loop
exit:
  ret void
}

; Single-block self loop: not marked.
define void @self_loop(i1 %c) #3 gc "cangjie" {
entry:
  br label %spin
spin:
  br i1 %c, label %spin, label %exit
exit:
  ret void
}

; Two-entry cycle a <-> b: LoopInfo finds no loop here.
; POLL-LABEL: define void @irreducible(
; POLL-NEXT: entry:
; POLL-NEXT: call void @CJ_MCC_Poll()
define void @irreducible(i1 %c, i1 %d) #4 gc "cangjie" {
entry:
  br i1 %c, label %a, label %b
a:
  br i1 %d, label %b, label %exit
b:
  br label %a
exit:
  ret void
}

; Irreducible cycle reached only after a diamond, with a three-block ring.
; POLL-LABEL: define void @irreducible_nested(
; POLL-NEXT: entry:
; POLL-NEXT: call void @CJ_MCC_Poll()
define void @irreducible_nested(i1 %c, i1 %d, i1 %e) #5 gc "cangjie" {
entry:
  br i1 %c, label %pre, label %exit
pre:
  br i1 %d, label %x, label %y
x:
  br label %y
y:
  br label %z
z:
  br i1 %e, label %x, label %exit
exit:
  ret void
}

attributes #0 = { "tag-straight" }
attributes #1 = { "tag-dead-cycle" }
attributes #2 = { "tag-natural" }
attributes #3 = { "tag-self-loop" }
attributes #4 = { "tag-irreducible" }
attributes #5 = { "tag-irreducible-nested" }

define void @gc.safepoint_poll() {
entry:
  call void @CJ_MCC_Poll()
  ret void
}

declare void @CJ_MCC_Poll()
