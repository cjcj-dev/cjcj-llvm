; Store forwarding from gcwrite.ref is pinned off so these checks cover
; read-to-read CSE only; it is tested in heap-ref-store-forward.ll.
; RUN: opt -passes=cj-barrier-opt -cj-heap-ref-store-forward=false -verify-each -S < %s | FileCheck %s
; RUN: opt -enable-new-pm=false -cj-barrier-opt -cj-heap-ref-store-forward=false -S < %s | FileCheck %s
; RUN: opt -passes=cj-barrier-opt -cj-heap-ref-read-cse=false -verify-each -S < %s | FileCheck %s --check-prefix=DISABLED

; A gcread.ref may only be reused when no path from the dominating read can
; reach a GC safepoint (ZGC may relocate / flip colors there) or write the slot.

target datalayout = "e-m:e-p:64:64-p1:64:64-i64:64-n8:16:32:64-S128"
target triple = "x86_64-unknown-linux-gnu"

declare ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1), ptr addrspace(1))
declare void @llvm.cj.gcwrite.ref(ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...)
declare void @CJ_MCC_HandleSafepoint() #0
declare void @gc.safepoint_poll()
declare void @external()

; ---------------------------------------------------------------------------
; Positive cases.
; ---------------------------------------------------------------------------

define i1 @cse_same_block(ptr addrspace(1) %obj) gc "cangjie" {
; CHECK-LABEL: @cse_same_block(
; CHECK:         [[R:%.*]] = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %f)
; CHECK-NOT:     @llvm.cj.gcread.ref
; CHECK:         icmp eq ptr addrspace(1) [[R]], [[R]]
; DISABLED-LABEL: @cse_same_block(
; DISABLED-COUNT-2: call ptr addrspace(1) @llvm.cj.gcread.ref
entry:
  %f = getelementptr inbounds i8, ptr addrspace(1) %obj, i64 8
  %r1 = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %f)
  %r2 = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %f)
  %c = icmp eq ptr addrspace(1) %r1, %r2
  ret i1 %c
}

; Dominated read across a diamond whose arms contain neither safepoints nor
; writes. Plain loads and reads of other fields are allowed in between.
define i1 @cse_dominated_diamond(ptr addrspace(1) %obj, i1 %c) gc "cangjie" {
; CHECK-LABEL: @cse_dominated_diamond(
; CHECK:       entry:
; CHECK:         [[R:%.*]] = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %f)
; CHECK:       then:
; CHECK:         call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %g)
; CHECK:       join:
; CHECK-NOT:     @llvm.cj.gcread.ref
; CHECK:         icmp eq ptr addrspace(1) [[R]], [[R]]
; DISABLED-LABEL: @cse_dominated_diamond(
; DISABLED-COUNT-3: call ptr addrspace(1) @llvm.cj.gcread.ref
entry:
  %f = getelementptr inbounds i8, ptr addrspace(1) %obj, i64 8
  %g = getelementptr inbounds i8, ptr addrspace(1) %obj, i64 16
  %r1 = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %f)
  br i1 %c, label %then, label %else

then:
  %o = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %g)
  br label %join

else:
  %ld = load i64, ptr addrspace(1) %g, align 8
  br label %join

join:
  %r2 = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %f)
  %eq = icmp eq ptr addrspace(1) %r1, %r2
  ret i1 %eq
}

; Loop-invariant field read: a read before a safepoint-free, write-free loop
; makes the in-loop read redundant (no speculative hoisting is needed).
define i64 @cse_loop_invariant(ptr addrspace(1) %obj, i64 %n) gc "cangjie" {
; CHECK-LABEL: @cse_loop_invariant(
; CHECK:       entry:
; CHECK:         [[R:%.*]] = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %f)
; CHECK:       loop:
; CHECK-NOT:     @llvm.cj.gcread.ref
; CHECK:         ptrtoint ptr addrspace(1) [[R]] to i64
; CHECK:       exit:
; DISABLED-LABEL: @cse_loop_invariant(
; DISABLED-COUNT-2: call ptr addrspace(1) @llvm.cj.gcread.ref
entry:
  %f = getelementptr inbounds i8, ptr addrspace(1) %obj, i64 8
  %r0 = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %f)
  br label %loop

loop:
  %i = phi i64 [ 0, %entry ], [ %i.next, %loop ]
  %acc = phi i64 [ 0, %entry ], [ %acc.next, %loop ]
  %r = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %f)
  %v = ptrtoint ptr addrspace(1) %r to i64
  %acc.next = add i64 %acc, %v
  %i.next = add i64 %i, 1
  %done = icmp eq i64 %i.next, %n
  br i1 %done, label %exit, label %loop

exit:
  %keep = ptrtoint ptr addrspace(1) %r0 to i64
  %res = add i64 %acc.next, %keep
  ret i64 %res
}

; A gcwrite.ref to a provably different field of the same object does not
; clobber the read slot.
define i1 @cse_across_disjoint_gcwrite(ptr addrspace(1) %obj, ptr addrspace(1) %v) gc "cangjie" {
; CHECK-LABEL: @cse_across_disjoint_gcwrite(
; CHECK:         [[R:%.*]] = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %f)
; CHECK-NEXT:    call void (ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...) @llvm.cj.gcwrite.ref(ptr addrspace(1) %v, ptr addrspace(1) %obj, ptr addrspace(1) %g)
; CHECK-NEXT:    icmp eq ptr addrspace(1) [[R]], [[R]]
; DISABLED-LABEL: @cse_across_disjoint_gcwrite(
; DISABLED-COUNT-2: call ptr addrspace(1) @llvm.cj.gcread.ref
entry:
  %f = getelementptr inbounds i8, ptr addrspace(1) %obj, i64 8
  %g = getelementptr inbounds i8, ptr addrspace(1) %obj, i64 16
  %r1 = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %f)
  call void (ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...) @llvm.cj.gcwrite.ref(ptr addrspace(1) %v, ptr addrspace(1) %obj, ptr addrspace(1) %g)
  %r2 = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %f)
  %c = icmp eq ptr addrspace(1) %r1, %r2
  ret i1 %c
}

; ---------------------------------------------------------------------------
; Negative soundness cases. Each function also contains a CSE-able pair so a
; regression that disables the kill checks (rather than the whole transform)
; is caught by the exact call counts.
; ---------------------------------------------------------------------------

; GC safepoint poll between the reads: both barriers must stay.
define i1 @keep_across_safepoint_poll(ptr addrspace(1) %obj) gc "cangjie" {
; CHECK-LABEL: @keep_across_safepoint_poll(
; CHECK:         [[R0:%.*]] = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %f)
; CHECK-NEXT:    call void @CJ_MCC_HandleSafepoint()
; CHECK-NEXT:    [[R2:%.*]] = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %f)
; CHECK-NEXT:    icmp eq ptr addrspace(1) [[R0]], [[R2]]
; CHECK-NOT:     @llvm.cj.gcread.ref
; CHECK:         ret i1
entry:
  %f = getelementptr inbounds i8, ptr addrspace(1) %obj, i64 8
  %r0 = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %f)
  %r1 = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %f)
  call void @CJ_MCC_HandleSafepoint()
  %r2 = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %f)
  %c1 = icmp eq ptr addrspace(1) %r1, %r2
  %c0 = icmp eq ptr addrspace(1) %r0, %r1
  %c = and i1 %c0, %c1
  ret i1 %c
}

; The poll function PlaceSafepoints inserts, and an ordinary call (which may
; safepoint and write anything), must both block reuse.
define i1 @keep_across_calls(ptr addrspace(1) %obj) gc "cangjie" {
; CHECK-LABEL: @keep_across_calls(
; CHECK:         call ptr addrspace(1) @llvm.cj.gcread.ref
; CHECK-NEXT:    call void @gc.safepoint_poll()
; CHECK-NEXT:    call ptr addrspace(1) @llvm.cj.gcread.ref
; CHECK-NEXT:    call void @external()
; CHECK-NEXT:    call ptr addrspace(1) @llvm.cj.gcread.ref
; CHECK-NOT:     @llvm.cj.gcread.ref
; CHECK:         ret i1
entry:
  %f = getelementptr inbounds i8, ptr addrspace(1) %obj, i64 8
  %r0 = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %f)
  call void @gc.safepoint_poll()
  %r1 = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %f)
  call void @external()
  %r2 = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %f)
  %c0 = icmp eq ptr addrspace(1) %r0, %r1
  %c1 = icmp eq ptr addrspace(1) %r1, %r2
  %c = and i1 %c0, %c1
  ret i1 %c
}

; gcwrite.ref to the same slot between the reads: both barriers must stay.
define i1 @keep_across_aliasing_gcwrite(ptr addrspace(1) %obj, ptr addrspace(1) %v) gc "cangjie" {
; CHECK-LABEL: @keep_across_aliasing_gcwrite(
; CHECK:         [[R0:%.*]] = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %f)
; CHECK-NEXT:    call void (ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...) @llvm.cj.gcwrite.ref(ptr addrspace(1) %v, ptr addrspace(1) %obj, ptr addrspace(1) %f)
; CHECK-NEXT:    [[R2:%.*]] = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %f)
; CHECK-NEXT:    icmp eq ptr addrspace(1) [[R0]], [[R2]]
; CHECK-NOT:     @llvm.cj.gcread.ref
; CHECK:         ret i1
entry:
  %f = getelementptr inbounds i8, ptr addrspace(1) %obj, i64 8
  %r0 = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %f)
  %r1 = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %f)
  call void (ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...) @llvm.cj.gcwrite.ref(ptr addrspace(1) %v, ptr addrspace(1) %obj, ptr addrspace(1) %f)
  %r2 = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %f)
  %c1 = icmp eq ptr addrspace(1) %r1, %r2
  %c0 = icmp eq ptr addrspace(1) %r0, %r1
  %c = and i1 %c0, %c1
  ret i1 %c
}

; gcwrite.ref through a different base argument may alias the same object, and
; a raw (non-ref) store overlapping the slot also clobbers it.
define i1 @keep_across_may_alias_writes(ptr addrspace(1) %obj, ptr addrspace(1) %other, ptr addrspace(1) %v) gc "cangjie" {
; CHECK-LABEL: @keep_across_may_alias_writes(
; CHECK:         call ptr addrspace(1) @llvm.cj.gcread.ref
; CHECK-NEXT:    call void (ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...) @llvm.cj.gcwrite.ref(ptr addrspace(1) %v, ptr addrspace(1) %other, ptr addrspace(1) %of)
; CHECK-NEXT:    call ptr addrspace(1) @llvm.cj.gcread.ref
; CHECK-NEXT:    store i32 0, ptr addrspace(1) %f4
; CHECK-NEXT:    call ptr addrspace(1) @llvm.cj.gcread.ref
; CHECK-NOT:     @llvm.cj.gcread.ref
; CHECK:         ret i1
entry:
  %f = getelementptr inbounds i8, ptr addrspace(1) %obj, i64 8
  %f4 = getelementptr inbounds i8, ptr addrspace(1) %obj, i64 12
  %of = getelementptr inbounds i8, ptr addrspace(1) %other, i64 8
  %r0 = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %f)
  call void (ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...) @llvm.cj.gcwrite.ref(ptr addrspace(1) %v, ptr addrspace(1) %other, ptr addrspace(1) %of)
  %r1 = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %f)
  store i32 0, ptr addrspace(1) %f4, align 4
  %r2 = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %f)
  %c0 = icmp eq ptr addrspace(1) %r0, %r1
  %c1 = icmp eq ptr addrspace(1) %r1, %r2
  %c = and i1 %c0, %c1
  ret i1 %c
}

; A safepoint on only one arm of a diamond (not dominating the second read)
; must still block reuse.
define i1 @keep_diamond_safepoint_one_arm(ptr addrspace(1) %obj, i1 %c) gc "cangjie" {
; CHECK-LABEL: @keep_diamond_safepoint_one_arm(
; CHECK:       entry:
; CHECK:         [[R1:%.*]] = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %f)
; CHECK-NOT:     @llvm.cj.gcread.ref
; CHECK:       then:
; CHECK-NEXT:    call void @CJ_MCC_HandleSafepoint()
; CHECK:       join:
; CHECK-NEXT:    [[R2:%.*]] = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %f)
; CHECK-NEXT:    icmp eq ptr addrspace(1) [[R1]], [[R2]]
entry:
  %f = getelementptr inbounds i8, ptr addrspace(1) %obj, i64 8
  %r0 = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %f)
  %r1 = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %f)
  br i1 %c, label %then, label %join

then:
  call void @CJ_MCC_HandleSafepoint()
  br label %join

join:
  %r2 = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %f)
  %eq = icmp eq ptr addrspace(1) %r1, %r2
  %eq0 = icmp eq ptr addrspace(1) %r0, %r1
  %res = and i1 %eq, %eq0
  ret i1 %res
}

; Loop with a safepoint poll in the latch: the in-loop read must be kept even
; though the pre-loop read dominates it.
define i64 @keep_loop_with_safepoint(ptr addrspace(1) %obj, i64 %n) gc "cangjie" {
; CHECK-LABEL: @keep_loop_with_safepoint(
; CHECK:       entry:
; CHECK:         call ptr addrspace(1) @llvm.cj.gcread.ref
; CHECK:       loop:
; CHECK:         [[R:%.*]] = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %f)
; CHECK:         ptrtoint ptr addrspace(1) [[R]] to i64
; CHECK:       latch:
; CHECK-NEXT:    call void @CJ_MCC_HandleSafepoint()
entry:
  %f = getelementptr inbounds i8, ptr addrspace(1) %obj, i64 8
  %r0 = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %f)
  br label %loop

loop:
  %i = phi i64 [ 0, %entry ], [ %i.next, %latch ]
  %acc = phi i64 [ 0, %entry ], [ %acc.next, %latch ]
  %r = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %f)
  %v = ptrtoint ptr addrspace(1) %r to i64
  %acc.next = add i64 %acc, %v
  %i.next = add i64 %i, 1
  %done = icmp eq i64 %i.next, %n
  br i1 %done, label %exit, label %latch

latch:
  call void @CJ_MCC_HandleSafepoint()
  br label %loop

exit:
  %keep = ptrtoint ptr addrspace(1) %r0 to i64
  %res = add i64 %acc.next, %keep
  ret i64 %res
}

; Single-block loop whose safepoint comes after the read: the back edge carries
; the poll into the path from the pre-loop read, so the in-loop read is kept.
define i64 @keep_self_loop_poll_after_read(ptr addrspace(1) %obj, i64 %n) gc "cangjie" {
; CHECK-LABEL: @keep_self_loop_poll_after_read(
; CHECK:       loop:
; CHECK:         [[R:%.*]] = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %f)
; CHECK-NEXT:    ptrtoint ptr addrspace(1) [[R]] to i64
; CHECK:         call void @CJ_MCC_HandleSafepoint()
entry:
  %f = getelementptr inbounds i8, ptr addrspace(1) %obj, i64 8
  %r0 = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %f)
  br label %loop

loop:
  %i = phi i64 [ 0, %entry ], [ %i.next, %loop ]
  %acc = phi i64 [ 0, %entry ], [ %acc.next, %loop ]
  %r = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %f)
  %v = ptrtoint ptr addrspace(1) %r to i64
  %acc.next = add i64 %acc, %v
  call void @CJ_MCC_HandleSafepoint()
  %i.next = add i64 %i, 1
  %done = icmp eq i64 %i.next, %n
  br i1 %done, label %exit, label %loop

exit:
  %keep = ptrtoint ptr addrspace(1) %r0 to i64
  %res = add i64 %acc.next, %keep
  ret i64 %res
}

attributes #0 = { "gc-safepoint" }
