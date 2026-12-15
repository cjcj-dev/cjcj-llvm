; REQUIRES: x86-registered-target, aarch64-registered-target
; RUN: llc --opaque-pointers --cangjie-pipeline -mtriple=x86_64-unknown-linux-gnu \
; RUN:   -print-after=cj-barrier-lowering -verify-machineinstrs -o /dev/null %s 2>&1 \
; RUN:   | FileCheck %s
; RUN: llc --opaque-pointers --cangjie-pipeline -mtriple=aarch64-unknown-linux-gnu \
; RUN:   -print-after=cj-barrier-lowering -verify-machineinstrs -o /dev/null %s 2>&1 \
; RUN:   | FileCheck %s --check-prefix=AARCH64
; RUN: llc --opaque-pointers --cangjie-pipeline -mtriple=aarch64-linux-android \
; RUN:   -print-after=cj-barrier-lowering -verify-machineinstrs -o /dev/null %s 2>&1 \
; RUN:   | FileCheck %s --check-prefix=ANDROID
;
; Verify W03 adversarial-review soundness fixes in CJBarrierLowering &
; CJStructTypeGCInfo:
; 1. P0-1a: select over two AS0 GlobalVariables lowers to static ref barriers.
; 2. P0-1a: PHI mixing a heap object and an AS0 GlobalVariable reconstructs a
;    parallel BaseObj PHI carrying inttoptr(1) on the global edge (never null).
; 3. P0-1a: record_mut native AS1 access on non-zero GEP of `this` reconstructs
;    companion $BP as BaseObj.
; 4. P0-2: AS0 Argument cast to AS1 is NOT treated as plain storage; it keeps
;    full ZGC read and write barriers.
; 5. P0-3: Native AS1 load off an inbounds GEP of an argument receiver keeps
;    CJ_MCC_ReadRefField in loadAccessor (never bare monotonic load without an
;    owner tag check).

target datalayout = "e-m:e-p:64:64-p1:64:64-i64:64-n8:16:32:64-S128"
target triple = "x86_64-unknown-linux-gnu"

%Node = type { i64, ptr addrspace(1) }

@g1 = global %Node zeroinitializer
@g2 = global %Node zeroinitializer

; 1: All leaves are AS0 GlobalVariables -> static ref barriers.
; CHECK-LABEL: define ptr addrspace(1) @select_two_globals(
; CHECK: call void @CJ_MCC_WriteStaticRef(ptr addrspace(1) %v, ptr %{{[0-9]+}})
; CHECK: load ptr addrspace(1), ptr %{{[0-9]+}}, align 8, !cj.colored.value
; CHECK: call ptr addrspace(1) @CJ_MCC_ReadStaticRef(ptr %{{[0-9]+}})
define ptr addrspace(1) @select_two_globals(i1 %c, ptr addrspace(1) %v) gc "cangjie" {
entry:
  %p1 = getelementptr inbounds %Node, ptr @g1, i64 0, i32 1
  %p2 = getelementptr inbounds %Node, ptr @g2, i64 0, i32 1
  %a1 = addrspacecast ptr %p1 to ptr addrspace(1)
  %a2 = addrspacecast ptr %p2 to ptr addrspace(1)
  %slot = select i1 %c, ptr addrspace(1) %a1, ptr addrspace(1) %a2
  store cj_strength(1) ptr addrspace(1) %v, ptr addrspace(1) %slot, align 8
  %r = load ptr addrspace(1), ptr addrspace(1) %slot, align 8
  ret ptr addrspace(1) %r
}

; 2: Mixed heap + global PHI reconstructs BaseObj PHI with inttoptr(1), and on
; non-Android AArch64 propagates bit 0 of BaseObj onto bit 63 of FieldSlot.
; CHECK-LABEL: define ptr addrspace(1) @phi_heap_and_global(
; CHECK: %cj.base.phi = phi ptr addrspace(1) [ null, %from_heap ], [ inttoptr (i64 1 to ptr addrspace(1)), %from_global ]
; CHECK-NOT: shl i64 {{.*}}, 63
; CHECK: call void @CJ_MCC_WriteRefField_Strong(ptr addrspace(1) %v, ptr addrspace(1) %cj.base.phi, ptr addrspace(1) %slot)
; CHECK-NOT: shl i64 {{.*}}, 63
; CHECK: call ptr addrspace(1) @CJ_MCC_ReadRefField(ptr addrspace(1) %cj.base.phi, ptr addrspace(1) %slot)
;
; AARCH64-LABEL: define ptr addrspace(1) @phi_heap_and_global(
; AARCH64: %cj.base.phi = phi ptr addrspace(1) [ null, %from_heap ], [ inttoptr (i64 1 to ptr addrspace(1)), %from_global ]
; AARCH64: %[[B1:[0-9]+]] = ptrtoint ptr addrspace(1) %cj.base.phi to i64
; AARCH64: %[[A1:[0-9]+]] = and i64 %[[B1]], 1
; AARCH64: %[[S1:[0-9]+]] = shl i64 %[[A1]], 63
; AARCH64: %[[O1:[0-9]+]] = or i64 %{{[0-9]+}}, %[[S1]]
; AARCH64: %[[T1:[0-9]+]] = inttoptr i64 %[[O1]] to ptr addrspace(1)
; AARCH64: call void @CJ_MCC_WriteRefField_Strong(ptr addrspace(1) %v, ptr addrspace(1) %cj.base.phi, ptr addrspace(1) %[[T1]])
; AARCH64: shl i64 %{{[0-9]+}}, 63
; AARCH64: call ptr addrspace(1) @CJ_MCC_ReadRefField(ptr addrspace(1) %cj.base.phi, ptr addrspace(1) %{{[0-9]+}})
;
; ANDROID-LABEL: define ptr addrspace(1) @phi_heap_and_global(
; ANDROID: %cj.base.phi = phi ptr addrspace(1) [ null, %from_heap ], [ inttoptr (i64 1 to ptr addrspace(1)), %from_global ]
; ANDROID-NOT: shl i64 {{.*}}, 63
; ANDROID: call void @CJ_MCC_WriteRefField_Strong(ptr addrspace(1) %v, ptr addrspace(1) %cj.base.phi, ptr addrspace(1) %slot)
; ANDROID-NOT: shl i64 {{.*}}, 63
; ANDROID: call ptr addrspace(1) @CJ_MCC_ReadRefField(ptr addrspace(1) %cj.base.phi, ptr addrspace(1) %slot)
define ptr addrspace(1) @phi_heap_and_global(i1 %c, ptr addrspace(1) %heap, ptr addrspace(1) %v) gc "cangjie" {
entry:
  br i1 %c, label %from_heap, label %from_global

from_heap:
  %hslot = getelementptr inbounds %Node, ptr addrspace(1) %heap, i64 0, i32 1
  br label %merge

from_global:
  %gslot0 = getelementptr inbounds %Node, ptr @g1, i64 0, i32 1
  %gslot = addrspacecast ptr %gslot0 to ptr addrspace(1)
  br label %merge

merge:
  %slot = phi ptr addrspace(1) [ %hslot, %from_heap ], [ %gslot, %from_global ]
  store cj_strength(1) ptr addrspace(1) %v, ptr addrspace(1) %slot, align 8
  %r = load ptr addrspace(1), ptr addrspace(1) %slot, align 8
  ret ptr addrspace(1) %r
}

; 3: record_mut native AS1 access reconstructs companion $BP as BaseObj.
; CHECK-LABEL: define ptr addrspace(1) @record_mut_native_as1(
; CHECK: call ptr addrspace(1) @CJ_MCC_ReadRefField(ptr addrspace(1) %bp, ptr addrspace(1) %slot)
define ptr addrspace(1) @record_mut_native_as1(ptr addrspace(1) %this, ptr addrspace(1) %bp) "record_mut" gc "cangjie" {
entry:
  %slot = getelementptr inbounds %Node, ptr addrspace(1) %this, i64 0, i32 1
  %r = load ptr addrspace(1), ptr addrspace(1) %slot, align 8
  ret ptr addrspace(1) %r
}

; 4: AS0 Argument cast to AS1 must NOT be treated as plain storage.
; CHECK-LABEL: define ptr addrspace(1) @as0_arg_cast_to_as1(
; CHECK: call void @CJ_MCC_WriteRefField_Strong
; CHECK: call void @__cj_store_barrier_medium_slow
; CHECK: call ptr addrspace(1) @CJ_MCC_LoadBarrierOnOopFieldPreloaded
; CHECK: call ptr addrspace(1) @CJ_MCC_ReadRefField
define ptr addrspace(1) @as0_arg_cast_to_as1(ptr %p_as0, ptr addrspace(1) %v) gc "cangjie" {
entry:
  %p1 = addrspacecast ptr %p_as0 to ptr addrspace(1)
  store cj_strength(1) ptr addrspace(1) %v, ptr addrspace(1) %p1, align 8
  %r = load ptr addrspace(1), ptr addrspace(1) %p1, align 8
  ret ptr addrspace(1) %r
}

; 5: Native AS1 load off an argument receiver must NOT take the bare-load
; inlinePlainReceiverRead shortcut.
; CHECK-LABEL: define ptr addrspace(1) @receiver_native_read_keeps_barrier(
; CHECK-NOT: load atomic
; CHECK: call ptr addrspace(1) @CJ_MCC_LoadBarrierOnOopFieldPreloaded
; CHECK-NOT: load atomic
; CHECK: call ptr addrspace(1) @CJ_MCC_ReadRefField(ptr addrspace(1) null, ptr addrspace(1) %slot)
; CHECK-NOT: load atomic
; CHECK: ret ptr addrspace(1)
define ptr addrspace(1) @receiver_native_read_keeps_barrier(ptr addrspace(1) %obj) gc "cangjie" {
entry:
  %slot = getelementptr inbounds %Node, ptr addrspace(1) %obj, i64 0, i32 1
  %r = load ptr addrspace(1), ptr addrspace(1) %slot, align 8
  ret ptr addrspace(1) %r
}

; 6: Loop-carried record_mut pointer with two accesses exercises BaseObjMemo
; invalidation when the folded BasePN is erased (P0-1).
; CHECK-LABEL: define ptr addrspace(1) @record_mut_loop(
; CHECK: call ptr addrspace(1) @CJ_MCC_ReadRefField(ptr addrspace(1) %bp, ptr addrspace(1) %p)
; CHECK: call ptr addrspace(1) @CJ_MCC_ReadRefField(ptr addrspace(1) %bp, ptr addrspace(1) %p_next)
; AARCH64-LABEL: define ptr addrspace(1) @record_mut_loop(
; AARCH64: call ptr addrspace(1) @CJ_MCC_ReadRefField(ptr addrspace(1) %bp, ptr addrspace(1) %p)
; AARCH64: call ptr addrspace(1) @CJ_MCC_ReadRefField(ptr addrspace(1) %bp, ptr addrspace(1) %p_next)
define ptr addrspace(1) @record_mut_loop(ptr addrspace(1) %this, ptr addrspace(1) %bp, i64 %n) "record_mut" gc "cangjie" {
entry:
  br label %loop

loop:
  %i = phi i64 [ 0, %entry ], [ %next_i, %loop ]
  %p = phi ptr addrspace(1) [ %this, %entry ], [ %p_next, %loop ]
  %v0 = load ptr addrspace(1), ptr addrspace(1) %p, align 8
  %p_next = getelementptr inbounds i8, ptr addrspace(1) %p, i64 8
  %v1 = load ptr addrspace(1), ptr addrspace(1) %p_next, align 8
  %next_i = add i64 %i, 1
  %done = icmp eq i64 %next_i, %n
  br i1 %done, label %exit, label %loop

exit:
  ret ptr addrspace(1) %v1
}
