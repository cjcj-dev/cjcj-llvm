; RUN: opt -passes=licm -S < %s | FileCheck %s

; The GC can clear a weak reference at any safepoint, and the loop safepoints
; are not visible as writes in the IR. A weak reference read must therefore run
; on every iteration: LICM must neither hoist it to the preheader nor sink it to
; the exit block, even though its operands are loop invariant and nothing in the
; loop writes to memory.

declare ptr addrspace(1) @llvm.cj.gcread.weakref(ptr addrspace(1), ptr addrspace(1))

define i64 @no_hoist(ptr addrspace(1) %obj, ptr addrspace(1) %field, i64 %n) gc "cangjie" {
; CHECK-LABEL: define i64 @no_hoist(
; CHECK-NOT:     @llvm.cj.gcread.weakref
; CHECK:       loop:
; CHECK:         call ptr addrspace(1) @llvm.cj.gcread.weakref(ptr addrspace(1) %obj, ptr addrspace(1) %field)
; CHECK:         br i1 %done, label %exit, label %loop
; CHECK:       exit:
; CHECK-NOT:     @llvm.cj.gcread.weakref
; CHECK:         ret i64
entry:
  br label %loop

loop:
  %i = phi i64 [ 0, %entry ], [ %i.next, %loop ]
  %live = phi i64 [ 0, %entry ], [ %live.next, %loop ]
  %ref = call ptr addrspace(1) @llvm.cj.gcread.weakref(ptr addrspace(1) %obj, ptr addrspace(1) %field)
  %alive = icmp ne ptr addrspace(1) %ref, null
  %inc = zext i1 %alive to i64
  %live.next = add i64 %live, %inc
  %i.next = add i64 %i, 1
  %done = icmp eq i64 %i.next, %n
  br i1 %done, label %exit, label %loop

exit:
  ret i64 %live.next
}

define ptr addrspace(1) @no_sink(ptr addrspace(1) %obj, ptr addrspace(1) %field, i64 %n) gc "cangjie" {
; CHECK-LABEL: define ptr addrspace(1) @no_sink(
; CHECK-NOT:     @llvm.cj.gcread.weakref
; CHECK:       loop:
; CHECK:         call ptr addrspace(1) @llvm.cj.gcread.weakref(ptr addrspace(1) %obj, ptr addrspace(1) %field)
; CHECK:         br i1 %done, label %exit, label %loop
; CHECK:       exit:
; CHECK-NOT:     @llvm.cj.gcread.weakref
; CHECK:         ret ptr addrspace(1)
entry:
  br label %loop

loop:
  %i = phi i64 [ 0, %entry ], [ %i.next, %loop ]
  %ref = call ptr addrspace(1) @llvm.cj.gcread.weakref(ptr addrspace(1) %obj, ptr addrspace(1) %field)
  %i.next = add i64 %i, 1
  %done = icmp eq i64 %i.next, %n
  br i1 %done, label %exit, label %loop

exit:
  ret ptr addrspace(1) %ref
}
