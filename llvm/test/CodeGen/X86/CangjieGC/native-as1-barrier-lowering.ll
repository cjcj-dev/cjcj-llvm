; REQUIRES: x86-registered-target
; RUN: opt --opaque-pointers --cangjie-pipeline \
; RUN:   -passes='cj-ir-verifier,always-inline,managed-abi-gate-verifier,cj-specific-opt,cj-barrier-opt,cj-rewrite-statepoint,verify' \
; RUN:   -S %s -o %t.opt.ll
; RUN: FileCheck %s --check-prefix=POSTOPT < %t.opt.ll
; RUN: llc --opaque-pointers --cangjie-pipeline -mtriple=x86_64-unknown-linux-gnu \
; RUN:   -print-after=cj-barrier-lowering -verify-machineinstrs -o - %t.opt.ll 2>&1 \
; RUN:   | FileCheck %s --check-prefix=LOWER
;
; End-to-end W03 verification: native AS1 load / store cj_strength(N) flow
; directly through CJIRVerifier, ManagedABIGateVerifier, CJSpecificOpt,
; CJBarrierOpt, CJRewriteStatepoint, and CJBarrierLowering -> x86_64 asm
; without CJGCInstrReplace / CJGCInstrRestore:
; 1. Native AS1 ref load with !cj.heap.slot skips @g_cjHeapRangeStart domain
;    check and emits ZGC read fast-path + CJ_MCC_LoadBarrierOnOopFieldPreloaded.
; 2. Native AS1 ref store cj_strength(1) / cj_strength(2) emit ZGC store
;    fast-path (Strong vs NoKeepAlive).
; 3. CJSpecificOpt promotes inbounds on ObjLayout GEP feeding a native AS1 load.
; 4. CJBarrierOpt elides stack-rooted AS1 load/store via !cj.plain.slot so
;    CJBarrierLowering leaves them barrier-free.
; 5. GlobalVariable-rooted AS1 load/store route directly to
;    CJ_MCC_ReadStaticRef / CJ_MCC_WriteStaticRef.
; 6. Residual Unknown-strength cj.gcwrite.ref intrinsic routes to
;    CJ_MCC_WriteRefField.

target datalayout = "e-m:e-p:64:64-p1:64:64-i64:64-n8:16:32:64-S128"
target triple = "x86_64-unknown-linux-gnu"

%ObjLayout.Node = type { ptr addrspace(1), ptr addrspace(1) }
%GlobalRec = type { ptr addrspace(1) }

@global_rec = global %GlobalRec zeroinitializer

declare void @observe(ptr addrspace(1))
declare void @llvm.cj.memset.p0(ptr, i8, i64, i1)
declare void @llvm.cj.gcwrite.ref(ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...)

; 1 + 3: ObjLayout GEP gets inbounds promoted by CJSpecificOpt, and !cj.heap.slot
; native AS1 load lowers directly to ZGC fast path without heap-range check.
; POSTOPT-LABEL: define ptr addrspace(1) @native_heap_load(
; POSTOPT: getelementptr inbounds %ObjLayout.Node, ptr addrspace(1) %obj
; POSTOPT: load ptr addrspace(1), ptr addrspace(1) %{{.*}}, align 8, !cj.heap.slot
; LOWER-LABEL: define ptr addrspace(1) @native_heap_load(
; LOWER-NOT: @g_cjHeapRangeStart
; LOWER: load ptr addrspace(1), ptr addrspace(1) {{.*}}, !cj.colored.value
; LOWER: call ptr addrspace(1) @CJ_MCC_LoadBarrierOnOopFieldPreloaded
define ptr addrspace(1) @native_heap_load(ptr addrspace(1) %obj) gc "cangjie" {
entry:
  %slot = getelementptr %ObjLayout.Node, ptr addrspace(1) %obj, i64 0, i32 1
  %v = load ptr addrspace(1), ptr addrspace(1) %slot, align 8, !tbaa !3, !cj.heap.slot !0
  ret ptr addrspace(1) %v
}

; 1b: !untrusted_ref survives CJRewriteStatepoint on native AS1 load and
; suppresses non-heap domain bypass in CJBarrierLowering.
; POSTOPT-LABEL: define ptr addrspace(1) @native_untrusted_load(
; POSTOPT: load ptr addrspace(1), ptr addrspace(1) %{{.*}}, align 8, !untrusted_ref !{{[0-9]+}}, !cj.heap.slot
; LOWER-LABEL: define ptr addrspace(1) @native_untrusted_load(
; LOWER: call ptr addrspace(1) @CJ_MCC_LoadBarrierOnOopFieldPreloaded
define ptr addrspace(1) @native_untrusted_load(ptr addrspace(1) %obj) gc "cangjie" {
entry:
  %slot = getelementptr inbounds %ObjLayout.Node, ptr addrspace(1) %obj, i64 0, i32 1
  %v = load ptr addrspace(1), ptr addrspace(1) %slot, align 8, !cj.heap.slot !0, !untrusted_ref !0
  ret ptr addrspace(1) %v
}

; 2: Native AS1 stores with cj_strength(1) and cj_strength(2) lower to Strong
; and NoKeepAlive ZGC store barriers respectively.
; LOWER-LABEL: define void @native_heap_stores(
; LOWER: call void @__cj_store_barrier_medium_slow
; LOWER: call void @CJ_MCC_StoreBarrierOnHeapFieldNoKeepAlive
define void @native_heap_stores(ptr addrspace(1) %obj, ptr addrspace(1) %val) gc "cangjie" {
entry:
  %s0 = getelementptr inbounds %ObjLayout.Node, ptr addrspace(1) %obj, i64 0, i32 0
  store cj_strength(1) ptr addrspace(1) %val, ptr addrspace(1) %s0, align 8, !cj.heap.slot !0
  %s1 = getelementptr inbounds %ObjLayout.Node, ptr addrspace(1) %obj, i64 0, i32 1
  store cj_strength(2) ptr addrspace(1) %val, ptr addrspace(1) %s1, align 8, !cj.heap.slot !0
  ret void
}

; 4: Stack-rooted local helper gets !cj.plain.slot attached by CJBarrierOpt and
; remains completely barrier-free in CJBarrierLowering.
; POSTOPT-LABEL: define internal ptr addrspace(1) @stack_helper(
; POSTOPT: store cj_strength(1) ptr addrspace(1) %v, ptr addrspace(1) %p, align 8, !cj.plain.slot
; POSTOPT: load ptr addrspace(1), ptr addrspace(1) %p, align 8, !cj.plain.slot
; LOWER-LABEL: define internal ptr addrspace(1) @stack_helper(
; LOWER-NOT: CJ_MCC_
; LOWER-NOT: @g_cjHeapRangeStart
; LOWER: store cj_strength(1) ptr addrspace(1) %v, ptr addrspace(1) %p, align 8, !cj.plain.slot
; LOWER: load ptr addrspace(1), ptr addrspace(1) %p, align 8, !cj.plain.slot
define internal ptr addrspace(1) @stack_helper(ptr addrspace(1) %p, ptr addrspace(1) %v) gc "cangjie" {
entry:
  store cj_strength(1) ptr addrspace(1) %v, ptr addrspace(1) %p, align 8
  %r = load ptr addrspace(1), ptr addrspace(1) %p, align 8
  ret ptr addrspace(1) %r
}

define ptr addrspace(1) @call_stack_helper(ptr addrspace(1) %v) gc "cangjie" {
entry:
  %a = alloca %GlobalRec, align 8
  call void @llvm.cj.memset.p0(ptr %a, i8 0, i64 8, i1 false)
  %a1 = addrspacecast ptr %a to ptr addrspace(1)
  %r = call ptr addrspace(1) @stack_helper(ptr addrspace(1) %a1, ptr addrspace(1) %v)
  ret ptr addrspace(1) %r
}

; 5: GlobalVariable cast to AS1 (after inlining a struct accessor) routes
; directly to static ref barriers (CJ_MCC_WriteStaticRef + ZGC static read).
; LOWER-LABEL: define ptr addrspace(1) @global_as1_routes_to_static(
; LOWER: call void @CJ_MCC_WriteStaticRef(ptr addrspace(1) %v, ptr %{{[0-9]+}})
; LOWER: load ptr addrspace(1), ptr %{{[0-9]+}}, align 8, !cj.colored.value
; LOWER: call ptr addrspace(1) @CJ_MCC_ReadStaticRef(ptr %{{[0-9]+}})
define internal ptr addrspace(1) @global_accessor(ptr addrspace(1) %g, ptr addrspace(1) %v) alwaysinline gc "cangjie" {
entry:
  store cj_strength(1) ptr addrspace(1) %v, ptr addrspace(1) %g, align 8
  %r = load ptr addrspace(1), ptr addrspace(1) %g, align 8
  ret ptr addrspace(1) %r
}

define ptr addrspace(1) @global_as1_routes_to_static(ptr addrspace(1) %v) gc "cangjie" {
entry:
  %g1 = addrspacecast ptr @global_rec to ptr addrspace(1)
  %r = call ptr addrspace(1) @global_accessor(ptr addrspace(1) %g1, ptr addrspace(1) %v)
  ret ptr addrspace(1) %r
}

; 6: Unknown-strength store stays cj.gcwrite.ref and lowers to CJ_MCC_WriteRefField.
; LOWER-LABEL: define void @unknown_strength_intrinsic(
; LOWER: call void @CJ_MCC_WriteRefField(ptr addrspace(1) %v, ptr addrspace(1) %obj, ptr addrspace(1) %slot)
define void @unknown_strength_intrinsic(ptr addrspace(1) %obj, ptr addrspace(1) %v) gc "cangjie" {
entry:
  %slot = getelementptr inbounds %ObjLayout.Node, ptr addrspace(1) %obj, i64 0, i32 0
  call void (ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...) @llvm.cj.gcwrite.ref(ptr addrspace(1) %v, ptr addrspace(1) %obj, ptr addrspace(1) %slot)
  ret void
}

; 7: Native AS1 loads across a statepoint in a loop share the slot-domain proof
; via %cj.inheap.known (single @g_cjHeapRangeStart check per iteration).
; LOWER-LABEL: define ptr addrspace(1) @native_loop_slot_domain(
; LOWER: loop:
; LOWER: @g_cjHeapRangeStart
; LOWER: [[KNOWN:%.*]] = phi i1 [ false, %loadAccessor ], [ true, %gcNoMarked ], [ true, %gcMarked ]
; LOWER: @llvm.cj.gc.statepoint
; LOWER: %p.reloc = call coldcc ptr addrspace(1) @llvm.cj.gc.relocate.p1
; LOWER: %b = getelementptr inbounds ptr, ptr addrspace(1) %p.reloc
; LOWER-NOT: @g_cjHeapRangeStart
; LOWER: br i1 [[KNOWN]], label %loadFast{{[0-9]+}}, label %loadAccessor{{[0-9]+}}
; LOWER: @CJ_MCC_LoadBarrierOnOopFieldPreloaded
; LOWER: @CJ_MCC_ReadRefField(ptr addrspace(1) null, ptr addrspace(1) %b)
define ptr addrspace(1) @native_loop_slot_domain(ptr addrspace(1) %p, i64 %n) gc "cangjie" {
entry:
  br label %loop

loop:
  %i = phi i64 [ 0, %entry ], [ %next, %loop ]
  %a = getelementptr inbounds ptr, ptr addrspace(1) %p, i64 %i
  %v1 = load ptr addrspace(1), ptr addrspace(1) %a, align 8
  call void @observe(ptr addrspace(1) %v1)
  %next = add i64 %i, 1
  %b = getelementptr inbounds ptr, ptr addrspace(1) %p, i64 %next
  %v2 = load ptr addrspace(1), ptr addrspace(1) %b, align 8
  %done = icmp eq i64 %next, %n
  br i1 %done, label %exit, label %loop

exit:
  ret ptr addrspace(1) %v2
}

; 8: Leaf loop over native AS1 loads gets full loop versioning + GC epoch hoisting
; (heap check hoisted out of loop; inner loop only checks %cj.loadbadmask.loop).
; LOWER-LABEL: define ptr addrspace(1) @native_leaf_loop_hoist(
; LOWER: %cj.loop.base = freeze ptr addrspace(1) %p
; LOWER: @g_cjHeapRangeStart
; LOWER: %cj.loop.interior = and i1
; LOWER: %cj.loadbadmask.loop.init = load i64
; LOWER: loop:
; LOWER-NOT: @g_cjHeapRangeStart
; LOWER: load ptr addrspace(1), ptr addrspace(1) %a, align 8, !cj.colored.value
; LOWER: and i64 %{{[0-9]+}}, %cj.loadbadmask.loop
; LOWER: @CJ_MCC_LoadBarrierOnOopFieldPreloaded
define ptr addrspace(1) @native_leaf_loop_hoist(ptr addrspace(1) %p, i64 %n) gc "cangjie" {
entry:
  br label %loop

loop:
  %i = phi i64 [ 0, %entry ], [ %next, %loop ]
  %a = getelementptr inbounds ptr, ptr addrspace(1) %p, i64 %i
  %v = load ptr addrspace(1), ptr addrspace(1) %a, align 8
  %next = add i64 %i, 1
  %done = icmp eq i64 %next, %n
  br i1 %done, label %exit, label %loop

exit:
  ret ptr addrspace(1) %v
}

!0 = !{}
!1 = !{!"Simple Cangjie TBAA"}
!2 = !{!"omnipotent char", !1}
!3 = !{!4, !5, i64 0}
!4 = !{!"ObjLayout.Node", !5, i64 0}
!5 = !{!"pointer", !2}
