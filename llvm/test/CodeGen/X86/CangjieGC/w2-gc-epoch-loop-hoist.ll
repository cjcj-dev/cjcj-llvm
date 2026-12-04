; REQUIRES: x86-registered-target, aarch64-registered-target
; RUN: llc -cj-barrier-domain-reuse=false --cangjie-pipeline -mtriple=x86_64-unknown-linux-gnu -verify-machineinstrs -print-after=cj-barrier-lowering -o /dev/null < %s 2>&1 | FileCheck %s --check-prefix=IR
; RUN: llc -cj-barrier-domain-reuse=false --cangjie-pipeline -mtriple=aarch64-unknown-linux-gnu -verify-machineinstrs -print-after=cj-barrier-lowering -o /dev/null < %s 2>&1 | FileCheck %s --check-prefix=IR
; RUN: llc -cj-barrier-domain-reuse=false --cangjie-pipeline -mtriple=x86_64-unknown-linux-gnu -verify-machineinstrs -o - < %s | FileCheck %s --check-prefix=X86
; RUN: llc -cj-barrier-domain-reuse=false --cangjie-pipeline -mtriple=aarch64-unknown-linux-gnu -verify-machineinstrs -o - < %s | FileCheck %s --check-prefix=A64
;
; Verify Level 1 (same-BB GC-Epoch caching across reads, writes, scalar stores,
; and gc-leaf calls; reset at non-leaf calls / statepoints / side-effect asm)
; and Level 2 (call-free natural loop preheader hoisting + header PHI +
; mandatory slow-edge reload flowing back to all latches; negative tests for
; loops containing gc.statepoint, ordinary calls, side-effect asm, or
; non-fast-path barriers).

; ============================================================================
; 1. Level 1: two strong reads in one BB share LoadBadMask via join PHI.
; ============================================================================
; IR-LABEL: define i8 addrspace(1)* @same_bb_two_reads(
; IR: %cj.gcdata = call i8* asm
; IR: %cj.loadbadmask = load i64
; IR: gcMarked:
; IR: call i8 addrspace(1)* @CJ_MCC_LoadBarrierOnOopFieldPreloaded(
; IR: %cj.gcdata.slow = call i8* asm
; IR: %cj.loadbadmask.slow = load i64
; IR: loadFinish:
; IR: %cj.loadbadmask.epoch = phi i64 {{.*}}[ %cj.loadbadmask, %gcNoMarked ], [ %cj.loadbadmask.slow, %gcMarked ]
; IR: loadFast{{[0-9]*}}:
; IR-NOT: call i8* asm
; IR-NOT: load i64, i64*
; IR: and i64 {{%.*}}, %cj.loadbadmask.epoch
; IR: ret i8 addrspace(1)*
define i8 addrspace(1)* @same_bb_two_reads(i8 addrspace(1)* %obj,
                                           i8 addrspace(1)* addrspace(1)* %s1,
                                           i8 addrspace(1)* addrspace(1)* %s2) gc "cangjie" {
entry:
  %a = call i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)* %obj, i8 addrspace(1)* addrspace(1)* %s1)
  %b = call i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)* %a, i8 addrspace(1)* addrspace(1)* %s2)
  ret i8 addrspace(1)* %b
}

; ============================================================================
; 2. Level 1: elided writes reuse StoreGoodMask across ordinary scalar/heap
;    stores and gc-leaf calls, but reset across non-leaf calls.
; ============================================================================
; IR-LABEL: define void @elided_writes_across_scalar_store_and_leaf(
; IR: %cj.gcdata = call i8* asm
; IR: %cj.storegoodmask = load i64
; IR: %cj.store.colored = or i64 {{.*}}, %cj.storegoodmask
; IR: store atomic i64 %cj.store.colored
; IR: store i64 42, i64* %scalar
; IR: call void @leaf_helper()
; IR-NOT: call i8* asm
; IR-NOT: load i64
; IR: %cj.store.colored{{[0-9]*}} = or i64 {{.*}}, %cj.storegoodmask
; IR: store atomic i64 %cj.store.colored{{[0-9]*}}
; IR: call void @may_gc()
; IR: call i8* asm
; IR: load i64
; IR: store atomic i64
; IR: ret void
define void @elided_writes_across_scalar_store_and_leaf(
    i8 addrspace(1)* %v1, i8 addrspace(1)* %v2, i8 addrspace(1)* %v3,
    i8 addrspace(1)* %obj,
    i8 addrspace(1)* addrspace(1)* %s1,
    i8 addrspace(1)* addrspace(1)* %s2,
    i8 addrspace(1)* addrspace(1)* %s3,
    i64* %scalar) gc "cangjie" {
entry:
  call void (i8 addrspace(1)*, i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)*, ...) @llvm.cj.gcwrite.ref(i8 addrspace(1)* %v1, i8 addrspace(1)* %obj, i8 addrspace(1)* addrspace(1)* %s1, i32 1), !cj.barrier.elided !0
  store i64 42, i64* %scalar, align 8
  call void @leaf_helper()
  call void (i8 addrspace(1)*, i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)*, ...) @llvm.cj.gcwrite.ref(i8 addrspace(1)* %v2, i8 addrspace(1)* %obj, i8 addrspace(1)* addrspace(1)* %s2, i32 1), !cj.barrier.elided !0
  call void @may_gc()
  call void (i8 addrspace(1)*, i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)*, ...) @llvm.cj.gcwrite.ref(i8 addrspace(1)* %v3, i8 addrspace(1)* %obj, i8 addrspace(1)* addrspace(1)* %s3, i32 1), !cj.barrier.elided !0
  ret void
}

; ============================================================================
; 3. Level 2: call-free natural loop with read barrier hoists to preheader,
;    builds header PHIs, and reloads on slow edge flowing back to latch.
; ============================================================================
; IR-LABEL: define i8 addrspace(1)* @loop_read_hoist(
; IR: preheader:
; IR: %cj.gcdata.loop.init = call i8* asm
; IR: %cj.loadbadmask.loop.init = load i64
; IR: br label %loop
; IR: loop:
; IR-DAG: %cj.loadbadmask.loop = phi i64 [ %cj.loadbadmask.epoch, %loadFinish ], [ %cj.loadbadmask.loop.init, %preheader ]
; IR-DAG: %cj.gcdata.loop = phi i8* [ %cj.gcdata.epoch, %loadFinish ], [ %cj.gcdata.loop.init, %preheader ]
; IR: loadFast:
; IR-NOT: call i8* asm
; IR: and i64 {{%.*}}, %cj.loadbadmask.loop
; IR: gcMarked:
; IR: call i8 addrspace(1)* @CJ_MCC_LoadBarrierOnOopFieldPreloaded(
; IR: %cj.gcdata.slow{{[0-9]*}} = call i8* asm
; IR: %cj.loadbadmask.slow{{[0-9]*}} = load i64
; IR: br label %loadFinish
; IR: loadFinish:
; IR-DAG: %cj.loadbadmask.epoch = phi i64 [ %cj.loadbadmask.loop, %gcNoMarked ], [ %cj.loadbadmask.slow{{[0-9]*}}, %gcMarked ]
; IR-DAG: %cj.gcdata.epoch = phi i8* [ %cj.gcdata.loop, %gcNoMarked ], [ %cj.gcdata.slow{{[0-9]*}}, %gcMarked ]
; IR: br i1 {{%.*}}, label %loop, label %exit
;
; X86-LABEL: loop_read_hoist:
; X86: movq 96(%r15),
; X86: callq CJ_MCC_LoadBarrierOnOopFieldPreloaded
; X86: movq 96(%r15),
; A64-LABEL: loop_read_hoist:
; A64: ldr {{x[0-9]+}}, [x28, #96]
; A64: bl CJ_MCC_LoadBarrierOnOopFieldPreloaded
; A64: ldr {{x[0-9]+}}, [x28, #96]
define i8 addrspace(1)* @loop_read_hoist(i8 addrspace(1)* %arr, i64 %n) gc "cangjie" {
entry:
  %base = bitcast i8 addrspace(1)* %arr to i8 addrspace(1)* addrspace(1)*
  br label %preheader
preheader:
  br label %loop
loop:
  %i = phi i64 [ 0, %preheader ], [ %next, %loop ]
  %cur = phi i8 addrspace(1)* [ %arr, %preheader ], [ %v, %loop ]
  %slot = getelementptr inbounds i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)* %base, i64 %i
  %v = call i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)* %arr, i8 addrspace(1)* addrspace(1)* %slot)
  %next = add nuw i64 %i, 1
  %cont = icmp ult i64 %next, %n
  br i1 %cont, label %loop, label %exit
exit:
  ret i8 addrspace(1)* %v
}

; ============================================================================
; 4. Level 2: multi-latch + multi-exit loop with mixed read & write barriers.
;    Bind EXACT SSA value names from every slow edge through every join PHI
;    back to BOTH latches and Header PHIs (no wildcard back-edge matching!).
; ============================================================================
; IR-LABEL: define i8 addrspace(1)* @loop_multilatch_read_write(
; IR: preheader:
; IR: %cj.gcdata.loop.init = call i8* asm
; IR-DAG: %cj.loadbadmask.loop.init = load i64
; IR-DAG: %cj.storegoodmask.loop.init = load i64
; IR-DAG: %cj.storebadmask.loop.init = load i32
; IR: br label %header
; IR: header:
; IR-DAG: %cj.storebadmask.loop = phi i32 [ [[SB_LF:%cj\.storebadmask\.epoch[0-9]*]], %latch2 ], [ [[SB_DONE:%cj\.storebadmask\.epoch[0-9]*]], %storeDone ], [ %cj.storebadmask.loop.init, %preheader ]
; IR-DAG: %cj.storegoodmask.loop = phi i64 [ [[SG_LF:%cj\.storegoodmask\.epoch[0-9]*]], %latch2 ], [ [[SG_DONE:%cj\.storegoodmask\.epoch[0-9]*]], %storeDone ], [ %cj.storegoodmask.loop.init, %preheader ]
; IR-DAG: %cj.loadbadmask.loop = phi i64 [ [[LB_LF:%cj\.loadbadmask\.epoch[0-9]*]], %latch2 ], [ [[LB_DONE:%cj\.loadbadmask\.epoch[0-9]*]], %storeDone ], [ %cj.loadbadmask.loop.init, %preheader ]
; IR-DAG: %cj.gcdata.loop = phi i8* [ [[GC_LF:%cj\.gcdata\.epoch[0-9]*]], %latch2 ], [ [[GC_DONE:%cj\.gcdata\.epoch[0-9]*]], %storeDone ], [ %cj.gcdata.loop.init, %preheader ]
; IR: gcMarked:
; IR: call i8 addrspace(1)* @CJ_MCC_LoadBarrierOnOopFieldPreloaded(
; IR: [[GC_GM:%cj\.gcdata\.slow[0-9]*]] = call i8* asm
; IR: [[LB_GM:%cj\.loadbadmask\.slow[0-9]*]] = load i64
; IR: [[SG_GM:%cj\.storegoodmask\.slow[0-9]*]] = load i64
; IR: [[SB_GM:%cj\.storebadmask\.slow[0-9]*]] = load i32
; IR: loadAccessor:
; IR: call i8 addrspace(1)* @CJ_MCC_ReadRefField(
; IR: [[GC_LA:%cj\.gcdata\.slow[0-9]*]] = call i8* asm
; IR: [[LB_LA:%cj\.loadbadmask\.slow[0-9]*]] = load i64
; IR: [[SG_LA:%cj\.storegoodmask\.slow[0-9]*]] = load i64
; IR: [[SB_LA:%cj\.storebadmask\.slow[0-9]*]] = load i32
; IR: loadFinish:
; IR-DAG: [[SB_LF]] = phi i32 [ %cj.storebadmask.loop, %gcNoMarked ], [ [[SB_GM]], %gcMarked ], [ [[SB_LA]], %loadAccessor ]
; IR-DAG: [[SG_LF]] = phi i64 [ %cj.storegoodmask.loop, %gcNoMarked ], [ [[SG_GM]], %gcMarked ], [ [[SG_LA]], %loadAccessor ]
; IR-DAG: [[LB_LF]] = phi i64 [ %cj.loadbadmask.loop, %gcNoMarked ], [ [[LB_GM]], %gcMarked ], [ [[LB_LA]], %loadAccessor ]
; IR-DAG: [[GC_LF]] = phi i8* [ %cj.gcdata.loop, %gcNoMarked ], [ [[GC_GM]], %gcMarked ], [ [[GC_LA]], %loadAccessor ]
; IR: storeAccessor:
; IR: call void @CJ_MCC_WriteRefField_Strong(
; IR: [[GC_SA:%cj\.gcdata\.slow[0-9]*]] = call i8* asm
; IR: [[LB_SA:%cj\.loadbadmask\.slow[0-9]*]] = load i64
; IR: [[SG_SA:%cj\.storegoodmask\.slow[0-9]*]] = load i64
; IR: [[SB_SA:%cj\.storebadmask\.slow[0-9]*]] = load i32
; IR: storeSlow:
; IR: call void @CJ_MCC_StoreBarrierOnHeapField(
; IR: [[GC_SS:%cj\.gcdata[0-9]*]] = call i8* asm
; IR: [[LB_SS:%cj\.loadbadmask\.slow[0-9]*]] = load i64
; IR: [[SG_SS:%cj\.storegoodmask\.slow[0-9]*]] = load i64
; IR: [[SB_SS:%cj\.storebadmask\.slow[0-9]*]] = load i32
; IR: storeFinish:
; IR-DAG: [[SB_SF:%cj\.storebadmask\.epoch[0-9]*]] = phi i32 [ [[SB_SS]], %storeSlow ], [ [[SB_LF]], %storeAppend ], [ [[SB_LF]], %storeFast ]
; IR-DAG: [[SG_SF:%cj\.storegoodmask\.epoch[0-9]*]] = phi i64 [ [[SG_SS]], %storeSlow ], [ [[SG_LF]], %storeAppend ], [ [[SG_LF]], %storeFast ]
; IR-DAG: [[LB_SF:%cj\.loadbadmask\.epoch[0-9]*]] = phi i64 [ [[LB_SS]], %storeSlow ], [ [[LB_LF]], %storeAppend ], [ [[LB_LF]], %storeFast ]
; IR-DAG: [[GC_SF:%cj\.gcdata\.epoch[0-9]*]] = phi i8* [ [[GC_SS]], %storeSlow ], [ [[GC_LF]], %storeAppend ], [ [[GC_LF]], %storeFast ]
; IR: storeDone:
; IR-DAG: [[SB_DONE]] = phi i32 [ [[SB_SF]], %storeFinish ], [ [[SB_SA]], %storeAccessor ]
; IR-DAG: [[SG_DONE]] = phi i64 [ [[SG_SF]], %storeFinish ], [ [[SG_SA]], %storeAccessor ]
; IR-DAG: [[LB_DONE]] = phi i64 [ [[LB_SF]], %storeFinish ], [ [[LB_SA]], %storeAccessor ]
; IR-DAG: [[GC_DONE]] = phi i8* [ [[GC_SF]], %storeFinish ], [ [[GC_SA]], %storeAccessor ]
define i8 addrspace(1)* @loop_multilatch_read_write(
    i8 addrspace(1)* %obj, i8 addrspace(1)* %val, i64 %n, i1 %flag) gc "cangjie" {
entry:
  %slots = bitcast i8 addrspace(1)* %obj to i8 addrspace(1)* addrspace(1)*
  br label %preheader
preheader:
  br label %header
header:
  %i = phi i64 [ 0, %preheader ], [ %i1, %latch1 ], [ %i2, %latch2 ]
  %slot = getelementptr inbounds i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)* %slots, i64 %i
  %v = call i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)* %obj, i8 addrspace(1)* addrspace(1)* %slot)
  %early = icmp eq i8 addrspace(1)* %v, null
  br i1 %early, label %exit1, label %body
body:
  br i1 %flag, label %latch1, label %latch2
latch1:
  call void (i8 addrspace(1)*, i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)*, ...) @llvm.cj.gcwrite.ref(i8 addrspace(1)* %val, i8 addrspace(1)* %obj, i8 addrspace(1)* addrspace(1)* %slot, i32 1)
  %i1 = add i64 %i, 1
  %c1 = icmp ult i64 %i1, %n
  br i1 %c1, label %header, label %exit2
latch2:
  %i2 = add i64 %i, 2
  %c2 = icmp ult i64 %i2, %n
  br i1 %c2, label %header, label %exit2
exit1:
  ret i8 addrspace(1)* null
exit2:
  ret i8 addrspace(1)* %v
}

; ============================================================================
; 5. Level 2: nested loop where outer has call, inner is call-free:
;    only inner loop is hoisted to inner.preheader!
; ============================================================================
; IR-LABEL: define i8 addrspace(1)* @nested_outer_call_inner_hoist(
; IR: outer.preheader:
; IR-NOT: .loop.init
; IR: inner.preheader:
; IR: %cj.gcdata.loop.init = call i8* asm
; IR: %cj.loadbadmask.loop.init = load i64
; IR: inner:
; IR: %cj.loadbadmask.loop = phi i64 [ %cj.loadbadmask.epoch, %loadFinish ], [ %cj.loadbadmask.loop.init, %inner.preheader ]
; IR: gcMarked:
; IR: %cj.gcdata.slow{{[0-9]*}} = call i8* asm
; IR: %cj.loadbadmask.slow{{[0-9]*}} = load i64
define i8 addrspace(1)* @nested_outer_call_inner_hoist(
    i8 addrspace(1)* %arr, i64 %m, i64 %n) gc "cangjie" {
entry:
  %slots = bitcast i8 addrspace(1)* %arr to i8 addrspace(1)* addrspace(1)*
  br label %outer.preheader
outer.preheader:
  br label %outer
outer:
  %o = phi i64 [ 0, %outer.preheader ], [ %o.next, %outer.latch ]
  call void @may_gc()
  br label %inner.preheader
inner.preheader:
  br label %inner
inner:
  %i = phi i64 [ 0, %inner.preheader ], [ %i.next, %inner ]
  %slot = getelementptr inbounds i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)* %slots, i64 %i
  %v = call i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)* %arr, i8 addrspace(1)* addrspace(1)* %slot)
  %i.next = add i64 %i, 1
  %ic = icmp ult i64 %i.next, %n
  br i1 %ic, label %inner, label %outer.latch
outer.latch:
  %o.next = add i64 %o, 1
  %oc = icmp ult i64 %o.next, %m
  br i1 %oc, label %outer, label %exit
exit:
  ret i8 addrspace(1)* %v
}

; ============================================================================
; 6. NEGATIVE: loop with gc.statepoint MUST NOT be hoisted!
; ============================================================================
; IR-LABEL: define i8 addrspace(1)* @loop_with_statepoint_no_hoist(
; IR: preheader:
; IR-NOT: .loop.init
; IR-NOT: call i8* asm
; IR: loop:
; IR-NOT: .loop = phi
; IR: call i8* asm
; IR: gc.statepoint
define i8 addrspace(1)* @loop_with_statepoint_no_hoist(
    i8 addrspace(1)* %arr, i64 %n) gc "cangjie" {
entry:
  %slots = bitcast i8 addrspace(1)* %arr to i8 addrspace(1)* addrspace(1)*
  br label %preheader
preheader:
  br label %loop
loop:
  %i = phi i64 [ 0, %preheader ], [ %next, %loop ]
  %slot = getelementptr inbounds i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)* %slots, i64 %i
  %v = call i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)* %arr, i8 addrspace(1)* addrspace(1)* %slot)
  %tok = call token (i64, i32, void ()*, i32, i32, ...) @llvm.experimental.gc.statepoint.p0f_isVoidf(i64 0, i32 0, void ()* @may_gc, i32 0, i32 0, i32 0, i32 0)
  %next = add i64 %i, 1
  %cont = icmp ult i64 %next, %n
  br i1 %cont, label %loop, label %exit
exit:
  ret i8 addrspace(1)* %v
}

; ============================================================================
; 7. NEGATIVE: loop with ordinary non-leaf call MUST NOT be hoisted!
; ============================================================================
; IR-LABEL: define i8 addrspace(1)* @loop_with_call_no_hoist(
; IR: preheader:
; IR-NOT: .loop.init
; IR-NOT: call i8* asm
; IR: loop:
; IR-NOT: .loop = phi
; IR: call i8* asm
; IR: call void @may_gc()
define i8 addrspace(1)* @loop_with_call_no_hoist(
    i8 addrspace(1)* %arr, i64 %n) gc "cangjie" {
entry:
  %slots = bitcast i8 addrspace(1)* %arr to i8 addrspace(1)* addrspace(1)*
  br label %preheader
preheader:
  br label %loop
loop:
  %i = phi i64 [ 0, %preheader ], [ %next, %loop ]
  %slot = getelementptr inbounds i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)* %slots, i64 %i
  %v = call i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)* %arr, i8 addrspace(1)* addrspace(1)* %slot)
  call void @may_gc()
  %next = add i64 %i, 1
  %cont = icmp ult i64 %next, %n
  br i1 %cont, label %loop, label %exit
exit:
  ret i8 addrspace(1)* %v
}

; ============================================================================
; 8. NEGATIVE: loop with side-effect inline asm MUST NOT be hoisted!
; ============================================================================
; IR-LABEL: define i8 addrspace(1)* @loop_with_sideeffect_asm_no_hoist(
; IR: preheader:
; IR-NOT: .loop.init
; IR-NOT: call i8* asm
; IR: loop:
; IR-NOT: .loop = phi
; IR: call i8* asm
; IR: call void asm sideeffect
define i8 addrspace(1)* @loop_with_sideeffect_asm_no_hoist(
    i8 addrspace(1)* %arr, i64 %n) gc "cangjie" {
entry:
  %slots = bitcast i8 addrspace(1)* %arr to i8 addrspace(1)* addrspace(1)*
  br label %preheader
preheader:
  br label %loop
loop:
  %i = phi i64 [ 0, %preheader ], [ %next, %loop ]
  %slot = getelementptr inbounds i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)* %slots, i64 %i
  %v = call i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)* %arr, i8 addrspace(1)* addrspace(1)* %slot)
  call void asm sideeffect "", "~{memory}"()
  %next = add i64 %i, 1
  %cont = icmp ult i64 %next, %n
  br i1 %cont, label %loop, label %exit
exit:
  ret i8 addrspace(1)* %v
}

; ============================================================================
; 9. Regression: mixed read + non-proven-heap store (!HeapSlot) chain in one BB
;    must preserve StoreFinishGCPhi across StoreAccessor join (no self-PHI).
; ============================================================================
; IR-LABEL: define void @same_bb_read_store_accessor_chain(
; IR: storeDone:
; IR: %cj.gcdata.epoch{{[0-9]*}} = phi i8* [ %cj.gcdata.current, %storeFinish ], [ %cj.gcdata.slow{{[0-9]*}}, %storeAccessor ]
; IR: storeFinish{{[0-9]+}}:
; IR: %cj.storegoodmask.epoch{{[0-9]*}} = phi i64
; IR: storeDone{{[0-9]+}}:
; IR: %cj.gcdata.epoch{{[0-9]*}} = phi i8* [ %cj.gcdata.current{{[0-9]*}}, %storeFinish{{[0-9]+}} ], [ %cj.gcdata.slow{{[0-9]*}}, %storeAccessor{{[0-9]+}} ]
; IR: ret void
define void @same_bb_read_store_accessor_chain(
    i8 addrspace(1)* %obj,
    i8 addrspace(1)* addrspace(1)* %r1,
    i8 addrspace(1)* addrspace(1)* %w1,
    i8 addrspace(1)* addrspace(1)* %r2,
    i8 addrspace(1)* addrspace(1)* %w2,
    i8 addrspace(1)* addrspace(1)* %w3) gc "cangjie" {
entry:
  %v1 = call i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)* %obj, i8 addrspace(1)* addrspace(1)* %r1)
  call void (i8 addrspace(1)*, i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)*, ...) @llvm.cj.gcwrite.ref(i8 addrspace(1)* %v1, i8 addrspace(1)* %obj, i8 addrspace(1)* addrspace(1)* %w1, i32 1)
  %v2 = call i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)* %obj, i8 addrspace(1)* addrspace(1)* %r2)
  call void (i8 addrspace(1)*, i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)*, ...) @llvm.cj.gcwrite.ref(i8 addrspace(1)* %v2, i8 addrspace(1)* %obj, i8 addrspace(1)* addrspace(1)* %w2, i32 1)
  call void (i8 addrspace(1)*, i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)*, ...) @llvm.cj.gcwrite.ref(i8 addrspace(1)* %v1, i8 addrspace(1)* %obj, i8 addrspace(1)* addrspace(1)* %w3, i32 1)
  ret void
}

; ============================================================================
; 10. NEGATIVE: single-successor callbr preheader MUST NOT hoist!
; ============================================================================
; IR-LABEL: define i8 addrspace(1)* @callbr_preheader_no_hoist(
; IR: preheader:
; IR-NOT: .loop.init
; IR-NOT: call i8* asm
; IR: callbr void asm sideeffect "", ""()
; IR: loop:
; IR-NOT: .loop = phi
; IR: call i8* asm
define i8 addrspace(1)* @callbr_preheader_no_hoist(
    i8 addrspace(1)* %arr, i64 %n) gc "cangjie" {
entry:
  %slots = bitcast i8 addrspace(1)* %arr to i8 addrspace(1)* addrspace(1)*
  br label %preheader
preheader:
  callbr void asm sideeffect "", ""() to label %loop []
loop:
  %i = phi i64 [ 0, %preheader ], [ %next, %loop ]
  %slot = getelementptr inbounds i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)* %slots, i64 %i
  %v = call i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)* %arr, i8 addrspace(1)* addrspace(1)* %slot)
  %next = add i64 %i, 1
  %cont = icmp ult i64 %next, %n
  br i1 %cont, label %loop, label %exit
exit:
  ret i8 addrspace(1)* %v
}

; ============================================================================
; 11. NEGATIVE: loop with leaf invoke / EH pad MUST NOT hoist!
; ============================================================================
; IR-LABEL: define i8 addrspace(1)* @ehpad_loop_no_hoist(
; IR: preheader:
; IR-NOT: .loop.init
; IR-NOT: call i8* asm
; IR: loop:
; IR-NOT: .loop = phi
; IR: call i8* asm
define i8 addrspace(1)* @ehpad_loop_no_hoist(
    i8 addrspace(1)* %arr, i64 %n) gc "cangjie" personality i8* bitcast (i32 (...)* @__gxx_personality_v0 to i8*) {
entry:
  %slots = bitcast i8 addrspace(1)* %arr to i8 addrspace(1)* addrspace(1)*
  br label %preheader
preheader:
  br label %loop
loop:
  %i = phi i64 [ 0, %preheader ], [ %next, %latch ]
  %slot = getelementptr inbounds i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)* %slots, i64 %i
  %v = call i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)* %arr, i8 addrspace(1)* addrspace(1)* %slot)
  invoke void @leaf_helper() to label %latch unwind label %lpad
lpad:
  %eh = landingpad { i8*, i32 } cleanup
  br label %latch
latch:
  %next = add i64 %i, 1
  %cont = icmp ult i64 %next, %n
  br i1 %cont, label %loop, label %exit
exit:
  ret i8 addrspace(1)* %v
}

; ============================================================================
; 12. NEGATIVE: natural loop enclosing a 2-entry irreducible inner cycle
;     MUST NOT hoist!
; ============================================================================
; IR-LABEL: define i8 addrspace(1)* @irreducible_inner_cycle_no_hoist(
; IR: preheader:
; IR-NOT: .loop.init
; IR-NOT: call i8* asm
; IR: header:
; IR-NOT: .loop = phi
; IR: left:
; IR: call i8* asm
define i8 addrspace(1)* @irreducible_inner_cycle_no_hoist(
    i8 addrspace(1)* %arr, i64 %n, i1 %sel, i1 %inner_cond) gc "cangjie" {
entry:
  %slots = bitcast i8 addrspace(1)* %arr to i8 addrspace(1)* addrspace(1)*
  br label %preheader
preheader:
  br label %header
header:
  %i = phi i64 [ 0, %preheader ], [ %next, %latch ]
  br i1 %sel, label %left, label %right
left:
  %slot = getelementptr inbounds i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)* %slots, i64 %i
  %v = call i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)* %arr, i8 addrspace(1)* addrspace(1)* %slot)
  br label %right
right:
  %cur = phi i8 addrspace(1)* [ %arr, %header ], [ %v, %left ]
  br i1 %inner_cond, label %left, label %latch
latch:
  %next = add i64 %i, 1
  %cont = icmp ult i64 %next, %n
  br i1 %cont, label %header, label %exit
exit:
  ret i8 addrspace(1)* %cur
}

; ============================================================================
; 13. Level 2: nested loops where BOTH outer and inner are call-free:
;     hoisted ONCE to outer.preheader; inner header carries PHI fed by outer
;     PHI and inner slow-edge reload, flowing back to outer latch & outer PHI!
; ============================================================================
; IR-LABEL: define i8 addrspace(1)* @nested_both_callfree_hoist(
; IR: outer.preheader:
; IR: %cj.gcdata.loop.init = call i8* asm
; IR: %cj.loadbadmask.loop.init = load i64
; IR: br label %outer
; IR: outer:
; IR-DAG: %cj.loadbadmask.loop = phi i64 [ [[LB_IN_FIN:%cj\.loadbadmask\.epoch[0-9]*]], %outer.latch ], [ %cj.loadbadmask.loop.init, %outer.preheader ]
; IR-DAG: %cj.gcdata.loop = phi i8* [ [[GC_IN_FIN:%cj\.gcdata\.epoch[0-9]*]], %outer.latch ], [ %cj.gcdata.loop.init, %outer.preheader ]
; IR: inner.preheader:
; IR-NOT: .loop.init
; IR-NOT: call i8* asm
; IR: inner:
; IR-DAG: [[LB_INNER:%cj\.loadbadmask\.epoch[0-9]*]] = phi i64 [ %cj.loadbadmask.loop, %inner.preheader ], [ [[LB_IN_FIN]], %loadFinish ]
; IR-DAG: [[GC_INNER:%cj\.gcdata\.epoch[0-9]*]] = phi i8* [ %cj.gcdata.loop, %inner.preheader ], [ [[GC_IN_FIN]], %loadFinish ]
; IR: gcMarked:
; IR: [[GC_SLOW:%cj\.gcdata\.slow[0-9]*]] = call i8* asm
; IR: [[LB_SLOW:%cj\.loadbadmask\.slow[0-9]*]] = load i64
; IR: loadAccessor:
; IR: [[GC_LA:%cj\.gcdata\.slow[0-9]*]] = call i8* asm
; IR: [[LB_LA:%cj\.loadbadmask\.slow[0-9]*]] = load i64
; IR: loadFinish:
; IR-DAG: [[LB_IN_FIN]] = phi i64 [ [[LB_INNER]], %gcNoMarked ], [ [[LB_SLOW]], %gcMarked ], [ [[LB_LA]], %loadAccessor ]
; IR-DAG: [[GC_IN_FIN]] = phi i8* [ [[GC_INNER]], %gcNoMarked ], [ [[GC_SLOW]], %gcMarked ], [ [[GC_LA]], %loadAccessor ]
define i8 addrspace(1)* @nested_both_callfree_hoist(
    i8 addrspace(1)* %arr, i64 %m, i64 %n) gc "cangjie" {
entry:
  %slots = bitcast i8 addrspace(1)* %arr to i8 addrspace(1)* addrspace(1)*
  br label %outer.preheader
outer.preheader:
  br label %outer
outer:
  %o = phi i64 [ 0, %outer.preheader ], [ %o.next, %outer.latch ]
  br label %inner.preheader
inner.preheader:
  br label %inner
inner:
  %i = phi i64 [ 0, %inner.preheader ], [ %i.next, %inner ]
  %slot = getelementptr inbounds i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)* %slots, i64 %i
  %v = call i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)* %arr, i8 addrspace(1)* addrspace(1)* %slot)
  %i.next = add i64 %i, 1
  %ic = icmp ult i64 %i.next, %n
  br i1 %ic, label %inner, label %outer.latch
outer.latch:
  %o.next = add i64 %o, 1
  %oc = icmp ult i64 %o.next, %m
  br i1 %oc, label %outer, label %exit
exit:
  ret i8 addrspace(1)* %v
}

declare i32 @__gxx_personality_v0(...)
declare void @may_gc()
declare void @leaf_helper() "gc-leaf-function"
declare i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)*)
declare void @llvm.cj.gcwrite.ref(i8 addrspace(1)*, i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)*, ...)
declare token @llvm.experimental.gc.statepoint.p0f_isVoidf(i64, i32, void ()*, i32, i32, ...)
!0 = !{}
