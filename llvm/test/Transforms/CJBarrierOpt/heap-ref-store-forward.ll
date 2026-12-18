; RUN: opt -passes=cj-barrier-opt -verify-each -S < %s | FileCheck %s
; RUN: opt -enable-new-pm=false -cj-barrier-opt -S < %s | FileCheck %s
; RUN: opt -passes=cj-barrier-opt -cj-heap-ref-store-forward=false -verify-each -S < %s | FileCheck %s --check-prefix=DISABLED

; A gcwrite.ref(V, Obj, F) makes a later gcread.ref(Obj, F) return V only when
; the write dominates the read and no path between them can reach a GC
; safepoint (where relocation and the good-color flip happen) or write the
; slot. Only explicitly Strong writes (i32 1) are sources: Unknown strength is
; resolved by the runtime and may be weak, and NoKeepAlive is weak. Weakref
; reads are never replaced.

target datalayout = "e-m:e-p:64:64-p1:64:64-i64:64-n8:16:32:64-S128"
target triple = "x86_64-unknown-linux-gnu"

declare ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1), ptr addrspace(1))
declare ptr addrspace(1) @llvm.cj.gcread.weakref(ptr addrspace(1), ptr addrspace(1))
declare void @llvm.cj.gcwrite.ref(ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...)
declare void @llvm.cj.atomic.store(ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), i32)
declare void @llvm.memset.p1.i64(ptr addrspace(1), i8, i64, i1)
declare void @llvm.memcpy.p1.p1.i64(ptr addrspace(1), ptr addrspace(1), i64, i1)
declare void @gc.safepoint_poll()
declare void @external()
declare void @escape(ptr addrspace(1))

; ---------------------------------------------------------------------------
; Positive cases.
; ---------------------------------------------------------------------------

define ptr addrspace(1) @fwd_same_block(ptr addrspace(1) %obj, ptr addrspace(1) %v) gc "cangjie" {
; CHECK-LABEL: @fwd_same_block(
; CHECK:         call void (ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...) @llvm.cj.gcwrite.ref(ptr addrspace(1) %v, ptr addrspace(1) %obj, ptr addrspace(1) %f, i32 1)
; CHECK-NOT:     @llvm.cj.gcread.ref
; CHECK:         ret ptr addrspace(1) %v
; DISABLED-LABEL: @fwd_same_block(
; DISABLED:       [[R:%.*]] = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %f)
; DISABLED:       ret ptr addrspace(1) [[R]]
entry:
  %f = getelementptr inbounds i8, ptr addrspace(1) %obj, i64 8
  call void (ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...) @llvm.cj.gcwrite.ref(ptr addrspace(1) %v, ptr addrspace(1) %obj, ptr addrspace(1) %f, i32 1)
  %r = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %f)
  ret ptr addrspace(1) %r
}

; The forwarded value also feeds the redundant second read.
define i1 @fwd_strong_and_chain(ptr addrspace(1) %obj, ptr addrspace(1) %v) gc "cangjie" {
; CHECK-LABEL: @fwd_strong_and_chain(
; CHECK-NOT:     @llvm.cj.gcread.ref
; CHECK:         icmp eq ptr addrspace(1) %v, %v
; Without forwarding, read CSE still folds the repeated read.
; DISABLED-LABEL: @fwd_strong_and_chain(
; DISABLED:         [[R:%.*]] = call ptr addrspace(1) @llvm.cj.gcread.ref
; DISABLED-NOT:     @llvm.cj.gcread.ref
; DISABLED:         icmp eq ptr addrspace(1) [[R]], [[R]]
entry:
  %f = getelementptr inbounds i8, ptr addrspace(1) %obj, i64 8
  call void (ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...) @llvm.cj.gcwrite.ref(ptr addrspace(1) %v, ptr addrspace(1) %obj, ptr addrspace(1) %f, i32 1)
  %r1 = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %f)
  %r2 = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %f)
  %c = icmp eq ptr addrspace(1) %r1, %r2
  ret i1 %c
}

; Writes to provably disjoint slots of the same object (barriered or plain)
; and reads of other slots do not block forwarding.
define ptr addrspace(1) @fwd_across_disjoint_writes(ptr addrspace(1) %obj, ptr addrspace(1) %v, ptr addrspace(1) %w) gc "cangjie" {
; CHECK-LABEL: @fwd_across_disjoint_writes(
; CHECK:         call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %h)
; CHECK-NOT:     @llvm.cj.gcread.ref
; CHECK:         ret ptr addrspace(1) %v
; DISABLED-LABEL: @fwd_across_disjoint_writes(
; DISABLED-COUNT-2: call ptr addrspace(1) @llvm.cj.gcread.ref
entry:
  %f = getelementptr inbounds i8, ptr addrspace(1) %obj, i64 8
  %g = getelementptr inbounds i8, ptr addrspace(1) %obj, i64 16
  %h = getelementptr inbounds i8, ptr addrspace(1) %obj, i64 24
  call void (ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...) @llvm.cj.gcwrite.ref(ptr addrspace(1) %v, ptr addrspace(1) %obj, ptr addrspace(1) %f, i32 1)
  call void (ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...) @llvm.cj.gcwrite.ref(ptr addrspace(1) %w, ptr addrspace(1) %obj, ptr addrspace(1) %g, i32 1)
  store i64 7, ptr addrspace(1) %h, align 8
  %o = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %h)
  %r = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %f)
  ret ptr addrspace(1) %r
}

; Two writes to the same slot: the later value is forwarded.
define ptr addrspace(1) @fwd_latest_write(ptr addrspace(1) %obj, ptr addrspace(1) %v, ptr addrspace(1) %w) gc "cangjie" {
; CHECK-LABEL: @fwd_latest_write(
; CHECK-NOT:     @llvm.cj.gcread.ref
; CHECK:         ret ptr addrspace(1) %w
; DISABLED-LABEL: @fwd_latest_write(
; DISABLED:       call ptr addrspace(1) @llvm.cj.gcread.ref
entry:
  %f = getelementptr inbounds i8, ptr addrspace(1) %obj, i64 8
  call void (ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...) @llvm.cj.gcwrite.ref(ptr addrspace(1) %v, ptr addrspace(1) %obj, ptr addrspace(1) %f, i32 1)
  call void (ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...) @llvm.cj.gcwrite.ref(ptr addrspace(1) %w, ptr addrspace(1) %obj, ptr addrspace(1) %f, i32 1)
  %r = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %f)
  ret ptr addrspace(1) %r
}

; A write after an earlier read of the same slot supersedes that read.
define i1 @fwd_write_after_read(ptr addrspace(1) %obj, ptr addrspace(1) %v) gc "cangjie" {
; CHECK-LABEL: @fwd_write_after_read(
; CHECK:         [[R0:%.*]] = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %f)
; CHECK-NEXT:    call void (ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...) @llvm.cj.gcwrite.ref(ptr addrspace(1) %v, ptr addrspace(1) %obj, ptr addrspace(1) %f, i32 1)
; CHECK-NEXT:    icmp eq ptr addrspace(1) [[R0]], %v
; DISABLED-LABEL: @fwd_write_after_read(
; DISABLED-COUNT-2: call ptr addrspace(1) @llvm.cj.gcread.ref
entry:
  %f = getelementptr inbounds i8, ptr addrspace(1) %obj, i64 8
  %r0 = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %f)
  call void (ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...) @llvm.cj.gcwrite.ref(ptr addrspace(1) %v, ptr addrspace(1) %obj, ptr addrspace(1) %f, i32 1)
  %r1 = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %f)
  %c = icmp eq ptr addrspace(1) %r0, %r1
  ret i1 %c
}

; Storing null forwards null.
define ptr addrspace(1) @fwd_null(ptr addrspace(1) %obj) gc "cangjie" {
; CHECK-LABEL: @fwd_null(
; CHECK-NOT:     @llvm.cj.gcread.ref
; CHECK:         ret ptr addrspace(1) null
; DISABLED-LABEL: @fwd_null(
; DISABLED:       call ptr addrspace(1) @llvm.cj.gcread.ref
entry:
  %f = getelementptr inbounds i8, ptr addrspace(1) %obj, i64 8
  call void (ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...) @llvm.cj.gcwrite.ref(ptr addrspace(1) null, ptr addrspace(1) %obj, ptr addrspace(1) %f, i32 1)
  %r = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %f)
  ret ptr addrspace(1) %r
}

; Dominating write across a diamond whose arms neither reach a safepoint nor
; write the slot.
define ptr addrspace(1) @fwd_dominated_diamond(ptr addrspace(1) %obj, ptr addrspace(1) %v, i1 %c) gc "cangjie" {
; CHECK-LABEL: @fwd_dominated_diamond(
; CHECK:       then:
; CHECK:         call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %g)
; CHECK:       join:
; CHECK-NOT:     @llvm.cj.gcread.ref
; CHECK:         ret ptr addrspace(1) %v
; DISABLED-LABEL: @fwd_dominated_diamond(
; DISABLED-COUNT-2: call ptr addrspace(1) @llvm.cj.gcread.ref
entry:
  %f = getelementptr inbounds i8, ptr addrspace(1) %obj, i64 8
  %g = getelementptr inbounds i8, ptr addrspace(1) %obj, i64 16
  call void (ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...) @llvm.cj.gcwrite.ref(ptr addrspace(1) %v, ptr addrspace(1) %obj, ptr addrspace(1) %f, i32 1)
  br i1 %c, label %then, label %else

then:
  %o = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %g)
  br label %join

else:
  %ld = load i64, ptr addrspace(1) %g, align 8
  br label %join

join:
  %r = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %f)
  ret ptr addrspace(1) %r
}

; Write before a safepoint-free, write-free loop forwards into the loop body.
define i64 @fwd_into_clean_loop(ptr addrspace(1) %obj, ptr addrspace(1) %v, i64 %n) gc "cangjie" {
; CHECK-LABEL: @fwd_into_clean_loop(
; CHECK:       loop:
; CHECK-NOT:     @llvm.cj.gcread.ref
; CHECK:         ptrtoint ptr addrspace(1) %v to i64
; DISABLED-LABEL: @fwd_into_clean_loop(
; DISABLED:     loop:
; DISABLED:       call ptr addrspace(1) @llvm.cj.gcread.ref
entry:
  %f = getelementptr inbounds i8, ptr addrspace(1) %obj, i64 8
  call void (ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...) @llvm.cj.gcwrite.ref(ptr addrspace(1) %v, ptr addrspace(1) %obj, ptr addrspace(1) %f, i32 1)
  br label %loop

loop:
  %i = phi i64 [ 0, %entry ], [ %i.next, %loop ]
  %acc = phi i64 [ 0, %entry ], [ %acc.next, %loop ]
  %r = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %f)
  %x = ptrtoint ptr addrspace(1) %r to i64
  %acc.next = add i64 %acc, %x
  %i.next = add i64 %i, 1
  %done = icmp eq i64 %i.next, %n
  br i1 %done, label %exit, label %loop

exit:
  ret i64 %acc.next
}

; ---------------------------------------------------------------------------
; Negative cases: the read barrier must stay.
; ---------------------------------------------------------------------------

; Safepoint poll: objects may be relocated / colors flipped.
define ptr addrspace(1) @keep_across_poll(ptr addrspace(1) %obj, ptr addrspace(1) %v) gc "cangjie" {
; CHECK-LABEL: @keep_across_poll(
; CHECK:         call void @gc.safepoint_poll()
; CHECK-NEXT:    [[R:%.*]] = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %f)
; CHECK-NEXT:    ret ptr addrspace(1) [[R]]
entry:
  %f = getelementptr inbounds i8, ptr addrspace(1) %obj, i64 8
  call void (ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...) @llvm.cj.gcwrite.ref(ptr addrspace(1) %v, ptr addrspace(1) %obj, ptr addrspace(1) %f, i32 1)
  call void @gc.safepoint_poll()
  %r = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %f)
  ret ptr addrspace(1) %r
}

; Any non-intrinsic call is a potential safepoint and may write the slot,
; including one the object escapes to.
define ptr addrspace(1) @keep_across_calls(ptr addrspace(1) %obj, ptr addrspace(1) %v) gc "cangjie" {
; CHECK-LABEL: @keep_across_calls(
; CHECK:         call void @external()
; CHECK-NEXT:    [[R1:%.*]] = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %f)
; CHECK:         call void @escape(ptr addrspace(1) %obj)
; CHECK-NEXT:    [[R2:%.*]] = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %f)
entry:
  %f = getelementptr inbounds i8, ptr addrspace(1) %obj, i64 8
  call void (ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...) @llvm.cj.gcwrite.ref(ptr addrspace(1) %v, ptr addrspace(1) %obj, ptr addrspace(1) %f, i32 1)
  call void @external()
  %r1 = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %f)
  call void (ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...) @llvm.cj.gcwrite.ref(ptr addrspace(1) %v, ptr addrspace(1) %obj, ptr addrspace(1) %f, i32 1)
  call void @escape(ptr addrspace(1) %obj)
  %r2 = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %f)
  %s = select i1 true, ptr addrspace(1) %r1, ptr addrspace(1) %r2
  ret ptr addrspace(1) %s
}

; Plain store to the same slot.
define ptr addrspace(1) @keep_across_plain_store(ptr addrspace(1) %obj, ptr addrspace(1) %v, ptr addrspace(1) %w) gc "cangjie" {
; CHECK-LABEL: @keep_across_plain_store(
; CHECK:         store ptr addrspace(1) %w, ptr addrspace(1) %f
; CHECK-NEXT:    [[R:%.*]] = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %f)
; CHECK-NEXT:    ret ptr addrspace(1) [[R]]
entry:
  %f = getelementptr inbounds i8, ptr addrspace(1) %obj, i64 8
  call void (ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...) @llvm.cj.gcwrite.ref(ptr addrspace(1) %v, ptr addrspace(1) %obj, ptr addrspace(1) %f, i32 1)
  store ptr addrspace(1) %w, ptr addrspace(1) %f, align 8
  %r = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %f)
  ret ptr addrspace(1) %r
}

; Store through a pointer that may alias the slot, and gcwrite.ref through a
; different base that may be the same object.
define ptr addrspace(1) @keep_across_may_alias(ptr addrspace(1) %obj, ptr addrspace(1) %other, ptr addrspace(1) %p, ptr addrspace(1) %v) gc "cangjie" {
; CHECK-LABEL: @keep_across_may_alias(
; CHECK:         store i64 0, ptr addrspace(1) %p
; CHECK-NEXT:    [[R1:%.*]] = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %f)
; CHECK:         call void (ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...) @llvm.cj.gcwrite.ref(ptr addrspace(1) %v, ptr addrspace(1) %other, ptr addrspace(1) %of, i32 1)
; CHECK-NEXT:    [[R2:%.*]] = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %f)
entry:
  %f = getelementptr inbounds i8, ptr addrspace(1) %obj, i64 8
  %of = getelementptr inbounds i8, ptr addrspace(1) %other, i64 8
  call void (ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...) @llvm.cj.gcwrite.ref(ptr addrspace(1) %v, ptr addrspace(1) %obj, ptr addrspace(1) %f, i32 1)
  store i64 0, ptr addrspace(1) %p, align 8
  %r1 = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %f)
  call void (ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...) @llvm.cj.gcwrite.ref(ptr addrspace(1) %r1, ptr addrspace(1) %obj, ptr addrspace(1) %f, i32 1)
  call void (ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...) @llvm.cj.gcwrite.ref(ptr addrspace(1) %v, ptr addrspace(1) %other, ptr addrspace(1) %of, i32 1)
  %r2 = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %f)
  ret ptr addrspace(1) %r2
}

; memset / memcpy over the object.
define ptr addrspace(1) @keep_across_mem_intrinsics(ptr addrspace(1) %obj, ptr addrspace(1) %src, ptr addrspace(1) %v) gc "cangjie" {
; CHECK-LABEL: @keep_across_mem_intrinsics(
; CHECK:         call void @llvm.memset.p1.i64(
; CHECK-NEXT:    [[R1:%.*]] = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %f)
; CHECK:         call void @llvm.memcpy.p1.p1.i64(
; CHECK-NEXT:    [[R2:%.*]] = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %f)
entry:
  %f = getelementptr inbounds i8, ptr addrspace(1) %obj, i64 8
  call void (ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...) @llvm.cj.gcwrite.ref(ptr addrspace(1) %v, ptr addrspace(1) %obj, ptr addrspace(1) %f, i32 1)
  call void @llvm.memset.p1.i64(ptr addrspace(1) %obj, i8 0, i64 32, i1 false)
  %r1 = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %f)
  call void (ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...) @llvm.cj.gcwrite.ref(ptr addrspace(1) %v, ptr addrspace(1) %obj, ptr addrspace(1) %f, i32 1)
  call void @llvm.memcpy.p1.p1.i64(ptr addrspace(1) %obj, ptr addrspace(1) %src, i64 32, i1 false)
  %r2 = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %f)
  %s = select i1 true, ptr addrspace(1) %r1, ptr addrspace(1) %r2
  ret ptr addrspace(1) %s
}

; Atomics, fences and Cangjie atomic intrinsics, even on other addresses.
define void @keep_across_atomics(ptr addrspace(1) %obj, ptr addrspace(1) %v, ptr addrspace(1) %a, ptr addrspace(1) %slot) gc "cangjie" {
; CHECK-LABEL: @keep_across_atomics(
; CHECK:         atomicrmw add
; CHECK-NEXT:    call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %f)
; CHECK:         cmpxchg
; CHECK-NEXT:    call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %f)
; CHECK:         fence seq_cst
; CHECK-NEXT:    call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %f)
; CHECK:         call void @llvm.cj.atomic.store(
; CHECK-NEXT:    call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %f)
; CHECK:         load atomic i64
; CHECK-NEXT:    call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %f)
entry:
  %f = getelementptr inbounds i8, ptr addrspace(1) %obj, i64 8
  call void (ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...) @llvm.cj.gcwrite.ref(ptr addrspace(1) %v, ptr addrspace(1) %obj, ptr addrspace(1) %f, i32 1)
  %x0 = atomicrmw add ptr addrspace(1) %a, i64 1 seq_cst
  %r0 = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %f)
  call void @escape(ptr addrspace(1) %r0)
  call void (ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...) @llvm.cj.gcwrite.ref(ptr addrspace(1) %v, ptr addrspace(1) %obj, ptr addrspace(1) %f, i32 1)
  %x1 = cmpxchg ptr addrspace(1) %a, i64 0, i64 1 seq_cst seq_cst
  %r1 = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %f)
  call void @escape(ptr addrspace(1) %r1)
  call void (ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...) @llvm.cj.gcwrite.ref(ptr addrspace(1) %v, ptr addrspace(1) %obj, ptr addrspace(1) %f, i32 1)
  fence seq_cst
  %r2 = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %f)
  call void @escape(ptr addrspace(1) %r2)
  call void (ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...) @llvm.cj.gcwrite.ref(ptr addrspace(1) %v, ptr addrspace(1) %obj, ptr addrspace(1) %f, i32 1)
  call void @llvm.cj.atomic.store(ptr addrspace(1) %v, ptr addrspace(1) %a, ptr addrspace(1) %slot, i32 5)
  %r3 = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %f)
  call void @escape(ptr addrspace(1) %r3)
  call void (ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...) @llvm.cj.gcwrite.ref(ptr addrspace(1) %v, ptr addrspace(1) %obj, ptr addrspace(1) %f, i32 1)
  %x4 = load atomic i64, ptr addrspace(1) %a acquire, align 8
  %r4 = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %f)
  call void @escape(ptr addrspace(1) %r4)
  ret void
}

; Volatile accesses, even to other addresses.
define void @keep_across_volatile(ptr addrspace(1) %obj, ptr addrspace(1) %v, ptr addrspace(1) %a) gc "cangjie" {
; CHECK-LABEL: @keep_across_volatile(
; CHECK:         load volatile i64
; CHECK-NEXT:    call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %f)
; CHECK:         store volatile i64
; CHECK-NEXT:    call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %f)
entry:
  %f = getelementptr inbounds i8, ptr addrspace(1) %obj, i64 8
  %g = getelementptr inbounds i8, ptr addrspace(1) %obj, i64 16
  call void (ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...) @llvm.cj.gcwrite.ref(ptr addrspace(1) %v, ptr addrspace(1) %obj, ptr addrspace(1) %f, i32 1)
  %x0 = load volatile i64, ptr addrspace(1) %a, align 8
  %r0 = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %f)
  call void @escape(ptr addrspace(1) %r0)
  call void (ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...) @llvm.cj.gcwrite.ref(ptr addrspace(1) %v, ptr addrspace(1) %obj, ptr addrspace(1) %f, i32 1)
  store volatile i64 1, ptr addrspace(1) %g, align 8
  %r1 = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %f)
  call void @escape(ptr addrspace(1) %r1)
  ret void
}

; Unknown strength (no operand, or explicit i32 0) is resolved by the runtime
; and may store a weak referent: not a forwarding source. Read CSE still
; applies to the second read of each slot.
define i1 @keep_unknown_strength(ptr addrspace(1) %obj, ptr addrspace(1) %v) gc "cangjie" {
; CHECK-LABEL: @keep_unknown_strength(
; CHECK:         call void (ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...) @llvm.cj.gcwrite.ref(ptr addrspace(1) %v, ptr addrspace(1) %obj, ptr addrspace(1) %f){{$}}
; CHECK-NEXT:    [[R:%.*]] = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %f)
; CHECK-NEXT:    call void (ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...) @llvm.cj.gcwrite.ref(ptr addrspace(1) %v, ptr addrspace(1) %obj, ptr addrspace(1) %g, i32 0)
; CHECK-NEXT:    [[S:%.*]] = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %g)
; CHECK-NOT:     @llvm.cj.gcread.ref
; CHECK:         icmp eq ptr addrspace(1) [[R]], [[R]]
; CHECK-NEXT:    icmp eq ptr addrspace(1) [[S]], [[S]]
entry:
  %f = getelementptr inbounds i8, ptr addrspace(1) %obj, i64 8
  %g = getelementptr inbounds i8, ptr addrspace(1) %obj, i64 16
  call void (ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...) @llvm.cj.gcwrite.ref(ptr addrspace(1) %v, ptr addrspace(1) %obj, ptr addrspace(1) %f)
  %r1 = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %f)
  call void (ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...) @llvm.cj.gcwrite.ref(ptr addrspace(1) %v, ptr addrspace(1) %obj, ptr addrspace(1) %g, i32 0)
  %s1 = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %g)
  %r2 = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %f)
  %s2 = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %g)
  %c1 = icmp eq ptr addrspace(1) %r1, %r2
  %c2 = icmp eq ptr addrspace(1) %s1, %s2
  %c = and i1 %c1, %c2
  ret i1 %c
}

; Weak (NoKeepAlive) writes are never forwarded, and weakref reads are never
; replaced.
define void @keep_weak(ptr addrspace(1) %obj, ptr addrspace(1) %v) gc "cangjie" {
; CHECK-LABEL: @keep_weak(
; CHECK:         call void (ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...) @llvm.cj.gcwrite.ref(ptr addrspace(1) %v, ptr addrspace(1) %obj, ptr addrspace(1) %f, i32 2)
; CHECK-NEXT:    [[R0:%.*]] = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %f)
; CHECK-NEXT:    call void @escape(ptr addrspace(1) [[R0]])
; CHECK:         [[R1:%.*]] = call ptr addrspace(1) @llvm.cj.gcread.weakref(ptr addrspace(1) %obj, ptr addrspace(1) %g)
; CHECK-NEXT:    call void @escape(ptr addrspace(1) [[R1]])
entry:
  %f = getelementptr inbounds i8, ptr addrspace(1) %obj, i64 8
  %g = getelementptr inbounds i8, ptr addrspace(1) %obj, i64 16
  call void (ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...) @llvm.cj.gcwrite.ref(ptr addrspace(1) %v, ptr addrspace(1) %obj, ptr addrspace(1) %f, i32 2)
  %r0 = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %f)
  call void @escape(ptr addrspace(1) %r0)
  call void (ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...) @llvm.cj.gcwrite.ref(ptr addrspace(1) %v, ptr addrspace(1) %obj, ptr addrspace(1) %g, i32 1)
  %r1 = call ptr addrspace(1) @llvm.cj.gcread.weakref(ptr addrspace(1) %obj, ptr addrspace(1) %g)
  call void @escape(ptr addrspace(1) %r1)
  ret void
}

; A write on only one arm does not dominate the read.
define ptr addrspace(1) @keep_write_one_arm(ptr addrspace(1) %obj, ptr addrspace(1) %v, i1 %c) gc "cangjie" {
; CHECK-LABEL: @keep_write_one_arm(
; CHECK:       join:
; CHECK-NEXT:    [[R:%.*]] = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %f)
; CHECK-NEXT:    ret ptr addrspace(1) [[R]]
entry:
  %f = getelementptr inbounds i8, ptr addrspace(1) %obj, i64 8
  br i1 %c, label %then, label %join

then:
  call void (ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...) @llvm.cj.gcwrite.ref(ptr addrspace(1) %v, ptr addrspace(1) %obj, ptr addrspace(1) %f, i32 1)
  br label %join

join:
  %r = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %f)
  ret ptr addrspace(1) %r
}

; Dominating write, but one arm rewrites the slot or reaches a safepoint.
define ptr addrspace(1) @keep_diamond_kill_one_arm(ptr addrspace(1) %obj, ptr addrspace(1) %v, ptr addrspace(1) %w, i1 %c, i1 %d) gc "cangjie" {
; CHECK-LABEL: @keep_diamond_kill_one_arm(
; CHECK:       join1:
; CHECK-NEXT:    [[R1:%.*]] = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %f)
; CHECK:       join2:
; CHECK-NEXT:    [[R2:%.*]] = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %f)
entry:
  %f = getelementptr inbounds i8, ptr addrspace(1) %obj, i64 8
  call void (ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...) @llvm.cj.gcwrite.ref(ptr addrspace(1) %v, ptr addrspace(1) %obj, ptr addrspace(1) %f, i32 1)
  br i1 %c, label %then1, label %join1

then1:
  call void (ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...) @llvm.cj.gcwrite.ref(ptr addrspace(1) %w, ptr addrspace(1) %obj, ptr addrspace(1) %f, i32 1)
  br label %join1

join1:
  %r1 = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %f)
  call void (ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...) @llvm.cj.gcwrite.ref(ptr addrspace(1) %v, ptr addrspace(1) %obj, ptr addrspace(1) %f, i32 1)
  br i1 %d, label %then2, label %join2

then2:
  call void @gc.safepoint_poll()
  br label %join2

join2:
  %r2 = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %f)
  %s = select i1 %c, ptr addrspace(1) %r1, ptr addrspace(1) %r2
  ret ptr addrspace(1) %s
}

; Write before the loop, but the loop body rewrites the slot after the read:
; the backedge brings a different value.
define i64 @keep_loop_backedge_write(ptr addrspace(1) %obj, ptr addrspace(1) %v, ptr addrspace(1) %w, i64 %n) gc "cangjie" {
; CHECK-LABEL: @keep_loop_backedge_write(
; CHECK:       loop:
; CHECK:         [[R:%.*]] = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %f)
; CHECK-NEXT:    ptrtoint ptr addrspace(1) [[R]] to i64
entry:
  %f = getelementptr inbounds i8, ptr addrspace(1) %obj, i64 8
  call void (ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...) @llvm.cj.gcwrite.ref(ptr addrspace(1) %v, ptr addrspace(1) %obj, ptr addrspace(1) %f, i32 1)
  br label %loop

loop:
  %i = phi i64 [ 0, %entry ], [ %i.next, %loop ]
  %acc = phi i64 [ 0, %entry ], [ %acc.next, %loop ]
  %r = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %f)
  %x = ptrtoint ptr addrspace(1) %r to i64
  %acc.next = add i64 %acc, %x
  call void (ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...) @llvm.cj.gcwrite.ref(ptr addrspace(1) %w, ptr addrspace(1) %obj, ptr addrspace(1) %f, i32 1)
  %i.next = add i64 %i, 1
  %done = icmp eq i64 %i.next, %n
  br i1 %done, label %exit, label %loop

exit:
  ret i64 %acc.next
}

; Write before the loop, but the loop polls for a safepoint.
define i64 @keep_loop_with_poll(ptr addrspace(1) %obj, ptr addrspace(1) %v, i64 %n) gc "cangjie" {
; CHECK-LABEL: @keep_loop_with_poll(
; CHECK:       loop:
; CHECK:         [[R:%.*]] = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %f)
; CHECK-NEXT:    ptrtoint ptr addrspace(1) [[R]] to i64
entry:
  %f = getelementptr inbounds i8, ptr addrspace(1) %obj, i64 8
  call void (ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...) @llvm.cj.gcwrite.ref(ptr addrspace(1) %v, ptr addrspace(1) %obj, ptr addrspace(1) %f, i32 1)
  br label %loop

loop:
  %i = phi i64 [ 0, %entry ], [ %i.next, %loop ]
  %acc = phi i64 [ 0, %entry ], [ %acc.next, %loop ]
  %r = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %f)
  %x = ptrtoint ptr addrspace(1) %r to i64
  %acc.next = add i64 %acc, %x
  call void @gc.safepoint_poll()
  %i.next = add i64 %i, 1
  %done = icmp eq i64 %i.next, %n
  br i1 %done, label %exit, label %loop

exit:
  ret i64 %acc.next
}

; Same offset but a different base object: a different slot key.
define ptr addrspace(1) @keep_other_object(ptr addrspace(1) %obj, ptr addrspace(1) %other, ptr addrspace(1) %v) gc "cangjie" {
; CHECK-LABEL: @keep_other_object(
; CHECK:         [[R:%.*]] = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %other, ptr addrspace(1) %of)
; CHECK-NEXT:    ret ptr addrspace(1) [[R]]
entry:
  %f = getelementptr inbounds i8, ptr addrspace(1) %obj, i64 8
  %of = getelementptr inbounds i8, ptr addrspace(1) %other, i64 8
  call void (ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...) @llvm.cj.gcwrite.ref(ptr addrspace(1) %v, ptr addrspace(1) %obj, ptr addrspace(1) %f, i32 1)
  %r = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %other, ptr addrspace(1) %of)
  ret ptr addrspace(1) %r
}
