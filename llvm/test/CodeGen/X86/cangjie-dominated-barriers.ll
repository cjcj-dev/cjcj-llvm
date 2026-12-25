; REQUIRES: aarch64-registered-target
; RUN: llc -mtriple=x86_64-unknown-linux-gnu -start-before=cj-barrier-lowering -stop-after=cj-barrier-lowering < %s | FileCheck %s
; RUN: llc -mtriple=aarch64-unknown-linux-gnu -start-before=cj-barrier-lowering -stop-after=cj-barrier-lowering < %s | FileCheck %s
; RUN: llc -mtriple=x86_64-unknown-linux-gnu -start-before=cj-barrier-lowering -verify-machineinstrs -filetype=null %s
; RUN: llc -mtriple=aarch64-unknown-linux-gnu -start-before=cj-barrier-lowering -verify-machineinstrs -filetype=null %s

; A barrier is redundant when a barrier on the same slot dominates it and no
; path from the last execution of that barrier crosses a safepoint. Statepoints
; do not end a basic block, so only the instructions between the two accesses
; count. ZGC flips the color masks at safepoints alone. The tests start after
; statepoint rewriting and keep the base unrelocated, so that the interval is
; the only thing which can reject a pair of accesses.

declare token @llvm.experimental.gc.statepoint.p0(i64, i32, ptr, i32, i32, ...)
declare ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1), ptr addrspace(1))
declare void @llvm.cj.gcwrite.ref(ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...)
declare void @use(ptr addrspace(1)) "gc-leaf-function"
declare void @poll()
declare void @native() "cj2c"

; The safepoint precedes the first load in its block.
; CHECK-LABEL: define void @safepoint_before_dominator(
; CHECK-COUNT-1: call {{.*}}@CJ_MCC_LoadBarrierOnOopFieldPreloaded(
; CHECK-NOT:     @CJ_MCC_LoadBarrierOnOopFieldPreloaded(
; CHECK:         ret void
define void @safepoint_before_dominator(ptr addrspace(1) %o, i1 %c) gc "cangjie" {
entry:
  %f = getelementptr i8, ptr addrspace(1) %o, i64 8, !cj.heap.slot !0
  %sp = call token (i64, i32, ptr, i32, i32, ...) @llvm.experimental.gc.statepoint.p0(i64 0, i32 0, ptr elementtype(void ()) @poll, i32 0, i32 0, i32 0, i32 0)
  %a = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %o, ptr addrspace(1) %f)
  call void @use(ptr addrspace(1) %a)
  br label %next

next:
  %b = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %o, ptr addrspace(1) %f)
  call void @use(ptr addrspace(1) %b)
  ret void
}

; The safepoint follows the second load in its block.
; CHECK-LABEL: define void @safepoint_after_access(
; CHECK-COUNT-1: call {{.*}}@CJ_MCC_LoadBarrierOnOopFieldPreloaded(
; CHECK-NOT:     @CJ_MCC_LoadBarrierOnOopFieldPreloaded(
; CHECK:         ret void
define void @safepoint_after_access(ptr addrspace(1) %o, i1 %c) gc "cangjie" {
entry:
  %f = getelementptr i8, ptr addrspace(1) %o, i64 8, !cj.heap.slot !0
  %a = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %o, ptr addrspace(1) %f)
  call void @use(ptr addrspace(1) %a)
  br label %next

next:
  %b = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %o, ptr addrspace(1) %f)
  call void @use(ptr addrspace(1) %b)
  %sp = call token (i64, i32, ptr, i32, i32, ...) @llvm.experimental.gc.statepoint.p0(i64 0, i32 0, ptr elementtype(void ()) @poll, i32 0, i32 0, i32 0, i32 0)
  ret void
}

; Each iteration polls, then loads the field twice.
; CHECK-LABEL: define void @loop_header_poll(
; CHECK-COUNT-1: call {{.*}}@CJ_MCC_LoadBarrierOnOopFieldPreloaded(
; CHECK-NOT:     @CJ_MCC_LoadBarrierOnOopFieldPreloaded(
; CHECK:         ret void
define void @loop_header_poll(ptr addrspace(1) %o, i1 %c) gc "cangjie" {
entry:
  %f = getelementptr i8, ptr addrspace(1) %o, i64 8, !cj.heap.slot !0
  br label %header

header:
  %sp = call token (i64, i32, ptr, i32, i32, ...) @llvm.experimental.gc.statepoint.p0(i64 0, i32 0, ptr elementtype(void ()) @poll, i32 0, i32 0, i32 0, i32 0)
  %a = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %o, ptr addrspace(1) %f)
  call void @use(ptr addrspace(1) %a)
  br i1 %c, label %body, label %exit

body:
  %b = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %o, ptr addrspace(1) %f)
  call void @use(ptr addrspace(1) %b)
  br label %header

exit:
  ret void
}

; Neither arm of the diamond has a safepoint.
; CHECK-LABEL: define void @safepoint_free_diamond(
; CHECK-COUNT-1: call {{.*}}@CJ_MCC_LoadBarrierOnOopFieldPreloaded(
; CHECK-NOT:     @CJ_MCC_LoadBarrierOnOopFieldPreloaded(
; CHECK:         ret void
define void @safepoint_free_diamond(ptr addrspace(1) %o, i1 %c) gc "cangjie" {
entry:
  %f = getelementptr i8, ptr addrspace(1) %o, i64 8, !cj.heap.slot !0
  %sp0 = call token (i64, i32, ptr, i32, i32, ...) @llvm.experimental.gc.statepoint.p0(i64 0, i32 0, ptr elementtype(void ()) @poll, i32 0, i32 0, i32 0, i32 0)
  %a = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %o, ptr addrspace(1) %f)
  call void @use(ptr addrspace(1) %a)
  br i1 %c, label %left, label %right

left:
  call void @use(ptr addrspace(1) %o)
  br label %join

right:
  br label %join

join:
  %b = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %o, ptr addrspace(1) %f)
  call void @use(ptr addrspace(1) %b)
  %sp1 = call token (i64, i32, ptr, i32, i32, ...) @llvm.experimental.gc.statepoint.p0(i64 0, i32 0, ptr elementtype(void ()) @poll, i32 0, i32 0, i32 0, i32 0)
  ret void
}

; A stored slot is load-good and store-good until the next safepoint.
; CHECK-LABEL: define void @store_then_load(
; CHECK-NOT:     @CJ_MCC_LoadBarrierOnOopFieldPreloaded(
; CHECK-COUNT-1: call void @__cj_store_barrier_medium_slow(
; CHECK-NOT:     @CJ_MCC_LoadBarrierOnOopFieldPreloaded(
; CHECK-NOT:     @__cj_store_barrier_medium_slow(
; CHECK:         ret void
define void @store_then_load(ptr addrspace(1) %o, i1 %c) gc "cangjie" {
entry:
  %f = getelementptr i8, ptr addrspace(1) %o, i64 8, !cj.heap.slot !0
  %sp = call token (i64, i32, ptr, i32, i32, ...) @llvm.experimental.gc.statepoint.p0(i64 0, i32 0, ptr elementtype(void ()) @poll, i32 0, i32 0, i32 0, i32 0)
  call void (ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...) @llvm.cj.gcwrite.ref(ptr addrspace(1) %o, ptr addrspace(1) %o, ptr addrspace(1) %f, i32 1)
  br label %next

next:
  %b = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %o, ptr addrspace(1) %f)
  call void (ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...) @llvm.cj.gcwrite.ref(ptr addrspace(1) %b, ptr addrspace(1) %o, ptr addrspace(1) %f, i32 1)
  ret void
}

; The annotation of an access proves the domain of its slot.
; CHECK-LABEL: define void @heap_slot_same_block(
; CHECK-COUNT-1: call {{.*}}@CJ_MCC_LoadBarrierOnOopFieldPreloaded(
; CHECK-NOT:     @CJ_MCC_LoadBarrierOnOopFieldPreloaded(
; CHECK:         ret void
define void @heap_slot_same_block(ptr addrspace(1) %o, i1 %c) gc "cangjie" {
  %f = getelementptr i8, ptr addrspace(1) %o, i64 8
  %a = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %o, ptr addrspace(1) %f), !cj.heap.slot !0
  call void @use(ptr addrspace(1) %a)
  %b = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %o, ptr addrspace(1) %f), !cj.heap.slot !0
  call void @use(ptr addrspace(1) %b)
  ret void
}

; CHECK-LABEL: define void @heap_slot_store(
; CHECK-COUNT-1: call void @__cj_store_barrier_medium_slow(
; CHECK-NOT:     @CJ_MCC_LoadBarrierOnOopFieldPreloaded(
; CHECK-NOT:     @__cj_store_barrier_medium_slow(
; CHECK:         ret void
define void @heap_slot_store(ptr addrspace(1) %o, i1 %c) gc "cangjie" {
  %f = getelementptr i8, ptr addrspace(1) %o, i64 8
  call void (ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...) @llvm.cj.gcwrite.ref(ptr addrspace(1) %o, ptr addrspace(1) %o, ptr addrspace(1) %f, i32 1), !cj.heap.slot !0
  %b = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %o, ptr addrspace(1) %f), !cj.heap.slot !0
  call void (ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...) @llvm.cj.gcwrite.ref(ptr addrspace(1) %b, ptr addrspace(1) %o, ptr addrspace(1) %f, i32 1), !cj.heap.slot !0
  ret void
}

; The remaining functions must keep the second barrier and test it against a
; mask loaded after the safepoint.

; CHECK-LABEL: define void @safepoint_after_dominator(
; CHECK:         %cj.loadbadmask{{.*}} = load
; CHECK:         call {{.*}}@CJ_MCC_LoadBarrierOnOopFieldPreloaded(
; CHECK:         @llvm.experimental.gc.statepoint
; CHECK:         %cj.loadbadmask{{.*}} = load
; CHECK:         call {{.*}}@CJ_MCC_LoadBarrierOnOopFieldPreloaded(
; CHECK:         ret void
define void @safepoint_after_dominator(ptr addrspace(1) %o, i1 %c) gc "cangjie" {
entry:
  %f = getelementptr i8, ptr addrspace(1) %o, i64 8, !cj.heap.slot !0
  %a = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %o, ptr addrspace(1) %f)
  call void @use(ptr addrspace(1) %a)
  %sp = call token (i64, i32, ptr, i32, i32, ...) @llvm.experimental.gc.statepoint.p0(i64 0, i32 0, ptr elementtype(void ()) @poll, i32 0, i32 0, i32 0, i32 0)
  br label %next

next:
  %b = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %o, ptr addrspace(1) %f)
  call void @use(ptr addrspace(1) %b)
  ret void
}

; CHECK-LABEL: define void @safepoint_before_access(
; CHECK:         %cj.loadbadmask{{.*}} = load
; CHECK:         call {{.*}}@CJ_MCC_LoadBarrierOnOopFieldPreloaded(
; CHECK:         @llvm.experimental.gc.statepoint
; CHECK:         %cj.loadbadmask{{.*}} = load
; CHECK:         call {{.*}}@CJ_MCC_LoadBarrierOnOopFieldPreloaded(
; CHECK:         ret void
define void @safepoint_before_access(ptr addrspace(1) %o, i1 %c) gc "cangjie" {
entry:
  %f = getelementptr i8, ptr addrspace(1) %o, i64 8, !cj.heap.slot !0
  %a = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %o, ptr addrspace(1) %f)
  call void @use(ptr addrspace(1) %a)
  br label %next

next:
  %sp = call token (i64, i32, ptr, i32, i32, ...) @llvm.experimental.gc.statepoint.p0(i64 0, i32 0, ptr elementtype(void ()) @poll, i32 0, i32 0, i32 0, i32 0)
  %b = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %o, ptr addrspace(1) %f)
  call void @use(ptr addrspace(1) %b)
  ret void
}

; CHECK-LABEL: define void @safepoint_in_one_arm(
; CHECK:         %cj.loadbadmask{{.*}} = load
; CHECK:         call {{.*}}@CJ_MCC_LoadBarrierOnOopFieldPreloaded(
; CHECK:         @llvm.experimental.gc.statepoint
; CHECK:         %cj.loadbadmask{{.*}} = load
; CHECK:         call {{.*}}@CJ_MCC_LoadBarrierOnOopFieldPreloaded(
; CHECK:         ret void
define void @safepoint_in_one_arm(ptr addrspace(1) %o, i1 %c) gc "cangjie" {
entry:
  %f = getelementptr i8, ptr addrspace(1) %o, i64 8, !cj.heap.slot !0
  %a = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %o, ptr addrspace(1) %f)
  call void @use(ptr addrspace(1) %a)
  br i1 %c, label %left, label %join

left:
  %sp = call token (i64, i32, ptr, i32, i32, ...) @llvm.experimental.gc.statepoint.p0(i64 0, i32 0, ptr elementtype(void ()) @poll, i32 0, i32 0, i32 0, i32 0)
  br label %join

join:
  %b = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %o, ptr addrspace(1) %f)
  call void @use(ptr addrspace(1) %b)
  ret void
}

; The safepoint follows the second load, but reaches it around the loop.
; CHECK-LABEL: define void @safepoint_on_backedge(
; CHECK-COUNT-2: call {{.*}}@CJ_MCC_LoadBarrierOnOopFieldPreloaded(
; CHECK-NOT:     @CJ_MCC_LoadBarrierOnOopFieldPreloaded(
; CHECK:         ret void
define void @safepoint_on_backedge(ptr addrspace(1) %o, i1 %c) gc "cangjie" {
entry:
  %f = getelementptr i8, ptr addrspace(1) %o, i64 8, !cj.heap.slot !0
  %a = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %o, ptr addrspace(1) %f)
  call void @use(ptr addrspace(1) %a)
  br label %loop

loop:
  %b = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %o, ptr addrspace(1) %f)
  call void @use(ptr addrspace(1) %b)
  %sp = call token (i64, i32, ptr, i32, i32, ...) @llvm.experimental.gc.statepoint.p0(i64 0, i32 0, ptr elementtype(void ()) @poll, i32 0, i32 0, i32 0, i32 0)
  br i1 %c, label %loop, label %exit

exit:
  ret void
}

; CHECK-LABEL: define void @safepoint_in_same_block(
; CHECK:         %cj.loadbadmask{{.*}} = load
; CHECK:         call {{.*}}@CJ_MCC_LoadBarrierOnOopFieldPreloaded(
; CHECK:         @llvm.experimental.gc.statepoint
; CHECK:         %cj.loadbadmask{{.*}} = load
; CHECK:         call {{.*}}@CJ_MCC_LoadBarrierOnOopFieldPreloaded(
; CHECK:         ret void
define void @safepoint_in_same_block(ptr addrspace(1) %o, i1 %c) gc "cangjie" {
  %f = getelementptr i8, ptr addrspace(1) %o, i64 8, !cj.heap.slot !0
  %a = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %o, ptr addrspace(1) %f)
  call void @use(ptr addrspace(1) %a)
  %sp = call token (i64, i32, ptr, i32, i32, ...) @llvm.experimental.gc.statepoint.p0(i64 0, i32 0, ptr elementtype(void ()) @poll, i32 0, i32 0, i32 0, i32 0)
  %b = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %o, ptr addrspace(1) %f)
  call void @use(ptr addrspace(1) %b)
  ret void
}

; CHECK-LABEL: define void @store_across_safepoint(
; CHECK-COUNT-2: call void @__cj_store_barrier_medium_slow(
; CHECK:         ret void
define void @store_across_safepoint(ptr addrspace(1) %o, i1 %c) gc "cangjie" {
entry:
  %f = getelementptr i8, ptr addrspace(1) %o, i64 8, !cj.heap.slot !0
  call void (ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...) @llvm.cj.gcwrite.ref(ptr addrspace(1) %o, ptr addrspace(1) %o, ptr addrspace(1) %f, i32 1)
  %sp = call token (i64, i32, ptr, i32, i32, ...) @llvm.experimental.gc.statepoint.p0(i64 0, i32 0, ptr elementtype(void ()) @poll, i32 0, i32 0, i32 0, i32 0)
  br label %next

next:
  call void (ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...) @llvm.cj.gcwrite.ref(ptr addrspace(1) %o, ptr addrspace(1) %o, ptr addrspace(1) %f, i32 1)
  ret void
}

; A native call which has yet to be wrapped enters a safe region.
; CHECK-LABEL: define void @native_call_between(
; CHECK-COUNT-2: call {{.*}}@CJ_MCC_LoadBarrierOnOopFieldPreloaded(
; CHECK-NOT:     @CJ_MCC_LoadBarrierOnOopFieldPreloaded(
; CHECK:         ret void
define void @native_call_between(ptr addrspace(1) %o, i1 %c) gc "cangjie" {
  %f = getelementptr i8, ptr addrspace(1) %o, i64 8, !cj.heap.slot !0
  %a = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %o, ptr addrspace(1) %f)
  call void @use(ptr addrspace(1) %a)
  call void @native()
  %b = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %o, ptr addrspace(1) %f)
  call void @use(ptr addrspace(1) %b)
  ret void
}

; The second access has no annotation. Its slot may be plain storage.
; CHECK-LABEL: define void @unknown_domain(
; CHECK-COUNT-2: call {{.*}}@CJ_MCC_LoadBarrierOnOopFieldPreloaded(
; CHECK-NOT:     @CJ_MCC_LoadBarrierOnOopFieldPreloaded(
; CHECK:         ret void
define void @unknown_domain(ptr addrspace(1) %o, i1 %c) gc "cangjie" {
  %f = getelementptr i8, ptr addrspace(1) %o, i64 8
  %a = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %o, ptr addrspace(1) %f), !cj.heap.slot !0
  call void @use(ptr addrspace(1) %a)
  %b = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %o, ptr addrspace(1) %f)
  call void @use(ptr addrspace(1) %b)
  ret void
}

; CHECK-LABEL: define void @different_offset(
; CHECK-COUNT-2: call {{.*}}@CJ_MCC_LoadBarrierOnOopFieldPreloaded(
; CHECK-NOT:     @CJ_MCC_LoadBarrierOnOopFieldPreloaded(
; CHECK:         ret void
define void @different_offset(ptr addrspace(1) %o, i1 %c) gc "cangjie" {
  %f = getelementptr i8, ptr addrspace(1) %o, i64 8, !cj.heap.slot !0
  %g = getelementptr i8, ptr addrspace(1) %o, i64 16, !cj.heap.slot !0
  %a = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %o, ptr addrspace(1) %f)
  call void @use(ptr addrspace(1) %a)
  %b = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %o, ptr addrspace(1) %g)
  call void @use(ptr addrspace(1) %b)
  ret void
}

!0 = !{}
