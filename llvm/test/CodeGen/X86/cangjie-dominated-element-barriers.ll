; REQUIRES: aarch64-registered-target
; RUN: llc -mtriple=x86_64-unknown-linux-gnu -start-before=cj-barrier-lowering -stop-after=cj-barrier-lowering < %s | FileCheck %s
; RUN: llc -mtriple=aarch64-unknown-linux-gnu -start-before=cj-barrier-lowering -stop-after=cj-barrier-lowering < %s | FileCheck %s
; RUN: llc -mtriple=x86_64-unknown-linux-gnu -start-before=cj-barrier-lowering -verify-machineinstrs -filetype=null %s
; RUN: llc -mtriple=aarch64-unknown-linux-gnu -start-before=cj-barrier-lowering -verify-machineinstrs -filetype=null %s

; An array element is the same slot as before if its base and all terms of its
; offset are the same. A dominating barrier on that slot makes a second one
; redundant until the next safepoint, like for a field with a constant offset.

declare token @llvm.experimental.gc.statepoint.p0(i64, i32, ptr, i32, i32, ...)
declare ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1), ptr addrspace(1))
declare void @llvm.cj.gcwrite.ref(ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...)
declare void @use(ptr addrspace(1)) "gc-leaf-function"
declare void @poll()

; Both loads use the same address.
; CHECK-LABEL: define void @same_element(
; CHECK-COUNT-1: call {{.*}}@CJ_MCC_LoadBarrierOnOopFieldPreloaded(
; CHECK-NOT:     @CJ_MCC_LoadBarrierOnOopFieldPreloaded(
; CHECK-NOT:     @__cj_store_barrier_medium_slow(
; CHECK:         ret void
define void @same_element(ptr addrspace(1) %o, ptr addrspace(1) %v, i64 %i, i64 %j, i1 %c) "frame-pointer"="all" gc "cangjie" {
entry:
  %p = getelementptr i8, ptr addrspace(1) %o, i64 16
  %f = getelementptr ptr addrspace(1), ptr addrspace(1) %p, i64 %i
  %a = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %o, ptr addrspace(1) %f), !cj.heap.slot !0
  call void @use(ptr addrspace(1) %a)
  br label %next

next:
  %b = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %o, ptr addrspace(1) %f), !cj.heap.slot !0
  call void @use(ptr addrspace(1) %b)
  ret void
}

; The address is computed again for the second load.
; CHECK-LABEL: define void @rematerialized_element(
; CHECK-COUNT-1: call {{.*}}@CJ_MCC_LoadBarrierOnOopFieldPreloaded(
; CHECK-NOT:     @CJ_MCC_LoadBarrierOnOopFieldPreloaded(
; CHECK-NOT:     @__cj_store_barrier_medium_slow(
; CHECK:         ret void
define void @rematerialized_element(ptr addrspace(1) %o, ptr addrspace(1) %v, i64 %i, i64 %j, i1 %c) "frame-pointer"="all" gc "cangjie" {
entry:
  %p = getelementptr i8, ptr addrspace(1) %o, i64 16
  %f = getelementptr ptr addrspace(1), ptr addrspace(1) %p, i64 %i
  %a = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %o, ptr addrspace(1) %f), !cj.heap.slot !0
  call void @use(ptr addrspace(1) %a)
  br label %next

next:
  %q = getelementptr i8, ptr addrspace(1) %o, i64 16
  %g = getelementptr ptr addrspace(1), ptr addrspace(1) %q, i64 %i
  %b = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %o, ptr addrspace(1) %g), !cj.heap.slot !0
  call void @use(ptr addrspace(1) %b)
  ret void
}

; The header is added before the index, then after it.
; CHECK-LABEL: define void @reordered_offset(
; CHECK-COUNT-1: call {{.*}}@CJ_MCC_LoadBarrierOnOopFieldPreloaded(
; CHECK-NOT:     @CJ_MCC_LoadBarrierOnOopFieldPreloaded(
; CHECK-NOT:     @__cj_store_barrier_medium_slow(
; CHECK:         ret void
define void @reordered_offset(ptr addrspace(1) %o, ptr addrspace(1) %v, i64 %i, i64 %j, i1 %c) "frame-pointer"="all" gc "cangjie" {
  %p = getelementptr i8, ptr addrspace(1) %o, i64 16
  %f = getelementptr ptr addrspace(1), ptr addrspace(1) %p, i64 %i
  %a = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %o, ptr addrspace(1) %f), !cj.heap.slot !0
  call void @use(ptr addrspace(1) %a)
  %q = getelementptr ptr addrspace(1), ptr addrspace(1) %o, i64 %i
  %g = getelementptr i8, ptr addrspace(1) %q, i64 16
  %b = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %o, ptr addrspace(1) %g), !cj.heap.slot !0
  call void @use(ptr addrspace(1) %b)
  ret void
}

; A slot with two variable terms.
; CHECK-LABEL: define void @two_indices(
; CHECK-COUNT-1: call {{.*}}@CJ_MCC_LoadBarrierOnOopFieldPreloaded(
; CHECK-NOT:     @CJ_MCC_LoadBarrierOnOopFieldPreloaded(
; CHECK-NOT:     @__cj_store_barrier_medium_slow(
; CHECK:         ret void
define void @two_indices(ptr addrspace(1) %o, ptr addrspace(1) %v, i64 %i, i64 %j, i1 %c) "frame-pointer"="all" gc "cangjie" {
  %p = getelementptr i8, ptr addrspace(1) %o, i64 16
  %r = getelementptr [4 x ptr addrspace(1)], ptr addrspace(1) %p, i64 %i
  %f = getelementptr ptr addrspace(1), ptr addrspace(1) %r, i64 %j
  %a = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %o, ptr addrspace(1) %f), !cj.heap.slot !0
  call void @use(ptr addrspace(1) %a)
  %s = getelementptr ptr addrspace(1), ptr addrspace(1) %p, i64 %j
  %g = getelementptr [4 x ptr addrspace(1)], ptr addrspace(1) %s, i64 %i
  %b = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %o, ptr addrspace(1) %g), !cj.heap.slot !0
  call void @use(ptr addrspace(1) %b)
  ret void
}

; CHECK-LABEL: define void @store_twice(
; CHECK-COUNT-1: call {{.*}}@__cj_store_barrier_medium_slow(
; CHECK-NOT:     @__cj_store_barrier_medium_slow(
; CHECK:         ret void
define void @store_twice(ptr addrspace(1) %o, ptr addrspace(1) %v, i64 %i, i64 %j, i1 %c) "frame-pointer"="all" gc "cangjie" {
  %p = getelementptr i8, ptr addrspace(1) %o, i64 16
  %f = getelementptr ptr addrspace(1), ptr addrspace(1) %p, i64 %i
  call void (ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...) @llvm.cj.gcwrite.ref(ptr addrspace(1) %v, ptr addrspace(1) %o, ptr addrspace(1) %f, i32 1), !cj.heap.slot !0
  call void (ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...) @llvm.cj.gcwrite.ref(ptr addrspace(1) %v, ptr addrspace(1) %o, ptr addrspace(1) %f, i32 1), !cj.heap.slot !0
  ret void
}

; Each iteration polls, then loads its element twice.
; CHECK-LABEL: define void @poll_then_element_loop(
; CHECK-COUNT-1: call {{.*}}@CJ_MCC_LoadBarrierOnOopFieldPreloaded(
; CHECK-NOT:     @CJ_MCC_LoadBarrierOnOopFieldPreloaded(
; CHECK-NOT:     @__cj_store_barrier_medium_slow(
; CHECK:         ret void
define void @poll_then_element_loop(ptr addrspace(1) %o, ptr addrspace(1) %v, i64 %i, i64 %j, i1 %c) "frame-pointer"="all" gc "cangjie" {
entry:
  %p = getelementptr i8, ptr addrspace(1) %o, i64 16
  br label %loop

loop:
  %k = phi i64 [ 0, %entry ], [ %k.next, %loop ]
  %sp = call token (i64, i32, ptr, i32, i32, ...) @llvm.experimental.gc.statepoint.p0(i64 0, i32 0, ptr elementtype(void ()) @poll, i32 0, i32 0, i32 0, i32 0)
  %f = getelementptr ptr addrspace(1), ptr addrspace(1) %p, i64 %k
  %a = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %o, ptr addrspace(1) %f), !cj.heap.slot !0
  call void @use(ptr addrspace(1) %a)
  %g = getelementptr ptr addrspace(1), ptr addrspace(1) %p, i64 %k
  %b = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %o, ptr addrspace(1) %g), !cj.heap.slot !0
  call void @use(ptr addrspace(1) %b)
  %k.next = add i64 %k, 1
  %done = icmp eq i64 %k.next, %i
  br i1 %done, label %exit, label %loop

exit:
  ret void
}

; The remaining functions must keep the second barrier.

; CHECK-LABEL: define void @safepoint_between_elements(
; CHECK-COUNT-2: call {{.*}}@CJ_MCC_LoadBarrierOnOopFieldPreloaded(
; CHECK-NOT:     @CJ_MCC_LoadBarrierOnOopFieldPreloaded(
; CHECK-NOT:     @__cj_store_barrier_medium_slow(
; CHECK:         ret void
define void @safepoint_between_elements(ptr addrspace(1) %o, ptr addrspace(1) %v, i64 %i, i64 %j, i1 %c) "frame-pointer"="all" gc "cangjie" {
  %p = getelementptr i8, ptr addrspace(1) %o, i64 16
  %f = getelementptr ptr addrspace(1), ptr addrspace(1) %p, i64 %i
  %a = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %o, ptr addrspace(1) %f), !cj.heap.slot !0
  call void @use(ptr addrspace(1) %a)
  %sp = call token (i64, i32, ptr, i32, i32, ...) @llvm.experimental.gc.statepoint.p0(i64 0, i32 0, ptr elementtype(void ()) @poll, i32 0, i32 0, i32 0, i32 0)
  %b = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %o, ptr addrspace(1) %f), !cj.heap.slot !0
  call void @use(ptr addrspace(1) %b)
  ret void
}

; CHECK-LABEL: define void @safepoint_in_one_arm(
; CHECK-COUNT-2: call {{.*}}@CJ_MCC_LoadBarrierOnOopFieldPreloaded(
; CHECK-NOT:     @CJ_MCC_LoadBarrierOnOopFieldPreloaded(
; CHECK-NOT:     @__cj_store_barrier_medium_slow(
; CHECK:         ret void
define void @safepoint_in_one_arm(ptr addrspace(1) %o, ptr addrspace(1) %v, i64 %i, i64 %j, i1 %c) "frame-pointer"="all" gc "cangjie" {
entry:
  %p = getelementptr i8, ptr addrspace(1) %o, i64 16
  %f = getelementptr ptr addrspace(1), ptr addrspace(1) %p, i64 %i
  %a = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %o, ptr addrspace(1) %f), !cj.heap.slot !0
  call void @use(ptr addrspace(1) %a)
  br i1 %c, label %left, label %join

left:
  %sp = call token (i64, i32, ptr, i32, i32, ...) @llvm.experimental.gc.statepoint.p0(i64 0, i32 0, ptr elementtype(void ()) @poll, i32 0, i32 0, i32 0, i32 0)
  br label %join

join:
  %b = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %o, ptr addrspace(1) %f), !cj.heap.slot !0
  call void @use(ptr addrspace(1) %b)
  ret void
}

; The poll follows the second load, but reaches it around the loop.
; CHECK-LABEL: define void @safepoint_on_backedge(
; CHECK-COUNT-2: call {{.*}}@CJ_MCC_LoadBarrierOnOopFieldPreloaded(
; CHECK-NOT:     @CJ_MCC_LoadBarrierOnOopFieldPreloaded(
; CHECK-NOT:     @__cj_store_barrier_medium_slow(
; CHECK:         ret void
define void @safepoint_on_backedge(ptr addrspace(1) %o, ptr addrspace(1) %v, i64 %i, i64 %j, i1 %c) "frame-pointer"="all" gc "cangjie" {
entry:
  %p = getelementptr i8, ptr addrspace(1) %o, i64 16
  %f = getelementptr ptr addrspace(1), ptr addrspace(1) %p, i64 %i
  %a = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %o, ptr addrspace(1) %f), !cj.heap.slot !0
  call void @use(ptr addrspace(1) %a)
  br label %loop

loop:
  %b = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %o, ptr addrspace(1) %f), !cj.heap.slot !0
  call void @use(ptr addrspace(1) %b)
  %sp = call token (i64, i32, ptr, i32, i32, ...) @llvm.experimental.gc.statepoint.p0(i64 0, i32 0, ptr elementtype(void ()) @poll, i32 0, i32 0, i32 0, i32 0)
  br i1 %c, label %loop, label %exit

exit:
  ret void
}

; CHECK-LABEL: define void @store_across_safepoint(
; CHECK-COUNT-2: call {{.*}}@__cj_store_barrier_medium_slow(
; CHECK-NOT:     @__cj_store_barrier_medium_slow(
; CHECK:         ret void
define void @store_across_safepoint(ptr addrspace(1) %o, ptr addrspace(1) %v, i64 %i, i64 %j, i1 %c) "frame-pointer"="all" gc "cangjie" {
  %p = getelementptr i8, ptr addrspace(1) %o, i64 16
  %f = getelementptr ptr addrspace(1), ptr addrspace(1) %p, i64 %i
  call void (ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...) @llvm.cj.gcwrite.ref(ptr addrspace(1) %v, ptr addrspace(1) %o, ptr addrspace(1) %f, i32 1), !cj.heap.slot !0
  %sp = call token (i64, i32, ptr, i32, i32, ...) @llvm.experimental.gc.statepoint.p0(i64 0, i32 0, ptr elementtype(void ()) @poll, i32 0, i32 0, i32 0, i32 0)
  call void (ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...) @llvm.cj.gcwrite.ref(ptr addrspace(1) %v, ptr addrspace(1) %o, ptr addrspace(1) %f, i32 1), !cj.heap.slot !0
  ret void
}

; CHECK-LABEL: define void @different_index(
; CHECK-COUNT-2: call {{.*}}@CJ_MCC_LoadBarrierOnOopFieldPreloaded(
; CHECK-NOT:     @CJ_MCC_LoadBarrierOnOopFieldPreloaded(
; CHECK-NOT:     @__cj_store_barrier_medium_slow(
; CHECK:         ret void
define void @different_index(ptr addrspace(1) %o, ptr addrspace(1) %v, i64 %i, i64 %j, i1 %c) "frame-pointer"="all" gc "cangjie" {
  %p = getelementptr i8, ptr addrspace(1) %o, i64 16
  %f = getelementptr ptr addrspace(1), ptr addrspace(1) %p, i64 %i
  %a = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %o, ptr addrspace(1) %f), !cj.heap.slot !0
  call void @use(ptr addrspace(1) %a)
  %g = getelementptr ptr addrspace(1), ptr addrspace(1) %p, i64 %j
  %b = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %o, ptr addrspace(1) %g), !cj.heap.slot !0
  call void @use(ptr addrspace(1) %b)
  ret void
}

; CHECK-LABEL: define void @different_scale(
; CHECK-COUNT-2: call {{.*}}@CJ_MCC_LoadBarrierOnOopFieldPreloaded(
; CHECK-NOT:     @CJ_MCC_LoadBarrierOnOopFieldPreloaded(
; CHECK-NOT:     @__cj_store_barrier_medium_slow(
; CHECK:         ret void
define void @different_scale(ptr addrspace(1) %o, ptr addrspace(1) %v, i64 %i, i64 %j, i1 %c) "frame-pointer"="all" gc "cangjie" {
  %p = getelementptr i8, ptr addrspace(1) %o, i64 16
  %f = getelementptr ptr addrspace(1), ptr addrspace(1) %p, i64 %i
  %a = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %o, ptr addrspace(1) %f), !cj.heap.slot !0
  call void @use(ptr addrspace(1) %a)
  %g = getelementptr i32, ptr addrspace(1) %p, i64 %i
  %b = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %o, ptr addrspace(1) %g), !cj.heap.slot !0
  call void @use(ptr addrspace(1) %b)
  ret void
}

; CHECK-LABEL: define void @different_constant(
; CHECK-COUNT-2: call {{.*}}@CJ_MCC_LoadBarrierOnOopFieldPreloaded(
; CHECK-NOT:     @CJ_MCC_LoadBarrierOnOopFieldPreloaded(
; CHECK-NOT:     @__cj_store_barrier_medium_slow(
; CHECK:         ret void
define void @different_constant(ptr addrspace(1) %o, ptr addrspace(1) %v, i64 %i, i64 %j, i1 %c) "frame-pointer"="all" gc "cangjie" {
  %p = getelementptr i8, ptr addrspace(1) %o, i64 16
  %f = getelementptr ptr addrspace(1), ptr addrspace(1) %p, i64 %i
  %a = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %o, ptr addrspace(1) %f), !cj.heap.slot !0
  call void @use(ptr addrspace(1) %a)
  %g = getelementptr i8, ptr addrspace(1) %f, i64 8
  %b = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %o, ptr addrspace(1) %g), !cj.heap.slot !0
  call void @use(ptr addrspace(1) %b)
  ret void
}

; CHECK-LABEL: define void @constant_and_variable(
; CHECK-COUNT-2: call {{.*}}@CJ_MCC_LoadBarrierOnOopFieldPreloaded(
; CHECK-NOT:     @CJ_MCC_LoadBarrierOnOopFieldPreloaded(
; CHECK-NOT:     @__cj_store_barrier_medium_slow(
; CHECK:         ret void
define void @constant_and_variable(ptr addrspace(1) %o, ptr addrspace(1) %v, i64 %i, i64 %j, i1 %c) "frame-pointer"="all" gc "cangjie" {
  %p = getelementptr i8, ptr addrspace(1) %o, i64 16
  %f = getelementptr ptr addrspace(1), ptr addrspace(1) %p, i64 %i
  %a = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %o, ptr addrspace(1) %p), !cj.heap.slot !0
  call void @use(ptr addrspace(1) %a)
  %b = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %o, ptr addrspace(1) %f), !cj.heap.slot !0
  call void @use(ptr addrspace(1) %b)
  ret void
}

; CHECK-LABEL: define void @extra_index(
; CHECK-COUNT-2: call {{.*}}@CJ_MCC_LoadBarrierOnOopFieldPreloaded(
; CHECK-NOT:     @CJ_MCC_LoadBarrierOnOopFieldPreloaded(
; CHECK-NOT:     @__cj_store_barrier_medium_slow(
; CHECK:         ret void
define void @extra_index(ptr addrspace(1) %o, ptr addrspace(1) %v, i64 %i, i64 %j, i1 %c) "frame-pointer"="all" gc "cangjie" {
  %p = getelementptr i8, ptr addrspace(1) %o, i64 16
  %f = getelementptr ptr addrspace(1), ptr addrspace(1) %p, i64 %i
  %a = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %o, ptr addrspace(1) %f), !cj.heap.slot !0
  call void @use(ptr addrspace(1) %a)
  %g = getelementptr ptr addrspace(1), ptr addrspace(1) %f, i64 %j
  %b = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %o, ptr addrspace(1) %g), !cj.heap.slot !0
  call void @use(ptr addrspace(1) %b)
  ret void
}

; CHECK-LABEL: define void @no_dominance(
; CHECK-COUNT-2: call {{.*}}@CJ_MCC_LoadBarrierOnOopFieldPreloaded(
; CHECK-NOT:     @CJ_MCC_LoadBarrierOnOopFieldPreloaded(
; CHECK-NOT:     @__cj_store_barrier_medium_slow(
; CHECK:         ret void
define void @no_dominance(ptr addrspace(1) %o, ptr addrspace(1) %v, i64 %i, i64 %j, i1 %c) "frame-pointer"="all" gc "cangjie" {
entry:
  %p = getelementptr i8, ptr addrspace(1) %o, i64 16
  %f = getelementptr ptr addrspace(1), ptr addrspace(1) %p, i64 %i
  br i1 %c, label %left, label %join

left:
  %a = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %o, ptr addrspace(1) %f), !cj.heap.slot !0
  call void @use(ptr addrspace(1) %a)
  br label %join

join:
  %b = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %o, ptr addrspace(1) %f), !cj.heap.slot !0
  call void @use(ptr addrspace(1) %b)
  ret void
}

; The second slot is the first one of the next iteration, not of this one.
; CHECK-LABEL: define void @adjacent_iterations(
; CHECK-COUNT-2: call {{.*}}@CJ_MCC_LoadBarrierOnOopFieldPreloaded(
; CHECK-NOT:     @CJ_MCC_LoadBarrierOnOopFieldPreloaded(
; CHECK-NOT:     @__cj_store_barrier_medium_slow(
; CHECK:         ret void
define void @adjacent_iterations(ptr addrspace(1) %o, ptr addrspace(1) %v, i64 %i, i64 %j, i1 %c) "frame-pointer"="all" gc "cangjie" {
entry:
  %p = getelementptr i8, ptr addrspace(1) %o, i64 16
  br label %loop

loop:
  %k = phi i64 [ 0, %entry ], [ %k.next, %loop ]
  %f = getelementptr ptr addrspace(1), ptr addrspace(1) %p, i64 %k
  %a = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %o, ptr addrspace(1) %f), !cj.heap.slot !0
  call void @use(ptr addrspace(1) %a)
  %k.next = add i64 %k, 1
  %g = getelementptr ptr addrspace(1), ptr addrspace(1) %p, i64 %k.next
  %b = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %o, ptr addrspace(1) %g), !cj.heap.slot !0
  call void @use(ptr addrspace(1) %b)
  %sp = call token (i64, i32, ptr, i32, i32, ...) @llvm.experimental.gc.statepoint.p0(i64 0, i32 0, ptr elementtype(void ()) @poll, i32 0, i32 0, i32 0, i32 0)
  %done = icmp eq i64 %k.next, %i
  br i1 %done, label %exit, label %loop

exit:
  ret void
}

; A load barrier does not make the slot store-good.
; CHECK-LABEL: define void @load_then_store(
; CHECK-COUNT-1: call {{.*}}@CJ_MCC_LoadBarrierOnOopFieldPreloaded(
; CHECK-NOT:     @CJ_MCC_LoadBarrierOnOopFieldPreloaded(
; CHECK-COUNT-1: call {{.*}}@__cj_store_barrier_medium_slow(
; CHECK-NOT:     @__cj_store_barrier_medium_slow(
; CHECK:         ret void
define void @load_then_store(ptr addrspace(1) %o, ptr addrspace(1) %v, i64 %i, i64 %j, i1 %c) "frame-pointer"="all" gc "cangjie" {
  %p = getelementptr i8, ptr addrspace(1) %o, i64 16
  %f = getelementptr ptr addrspace(1), ptr addrspace(1) %p, i64 %i
  %a = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %o, ptr addrspace(1) %f), !cj.heap.slot !0
  call void @use(ptr addrspace(1) %a)
  call void (ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...) @llvm.cj.gcwrite.ref(ptr addrspace(1) %v, ptr addrspace(1) %o, ptr addrspace(1) %f, i32 1), !cj.heap.slot !0
  ret void
}

!0 = !{}
