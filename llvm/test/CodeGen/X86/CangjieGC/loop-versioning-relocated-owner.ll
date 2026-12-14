; RUN: llc --cangjie-pipeline -O2 -verify-machineinstrs -print-after=cj-barrier-lowering -o /dev/null %s 2>&1 | FileCheck %s --check-prefix=IR
; RUN: llc --cangjie-pipeline -O2 -verify-machineinstrs -o - %s | FileCheck %s --check-prefix=ASM

target triple = "x86_64-unknown-linux-gnu"

; A 1-block scalar-writing loop with a safepoint poll and a purely-relocated
; owner PHI whose payload adds < 64 bytes (e.g., nbody advance inner loop)
; hoists the 64-byte interior check to the outermost relocated-owner preheader
; and versions the inner loop, removing per-iteration g_cjHeapRange checks.
;
; IR-LABEL: define void @relocated_owner_nested_versioning(
; IR: outer.pre:
; IR: [[FROZEN:%.*]] = freeze ptr addrspace(1) %arr
; IR: [[ADDR:%.*]] = ptrtoint ptr addrspace(1) [[FROZEN]] to i64
; IR: [[SHIFTED:%.*]] = lshr i64 [[ADDR]], 6
; IR: [[START:%.*]] = load i64, ptr @g_cjHeapRangeStart
; IR: [[SSHIFT:%.*]] = lshr i64 [[START]], 6
; IR: [[END:%.*]] = load i64, ptr @g_cjHeapRangeEnd
; IR: [[ESHIFT:%.*]] = lshr i64 [[END]], 6
; IR-DAG: icmp ugt i64 [[SHIFTED]], [[SSHIFT]]
; IR-DAG: [[NEXT:%.*]] = add i64 [[SHIFTED]], 1
; IR-DAG: icmp ult i64 [[NEXT]], [[ESHIFT]]
; IR: %cj.loop.interior = and i1
; IR: outer:
; IR: %outer.owner = phi ptr addrspace(1) [ [[FROZEN]], %outer.pre ], [ %outer.reloc, %outer.latch ]
; IR: inner.pre:
; IR-NOT: @g_cjHeapRange
; IR: br i1 %cj.loop.interior, label %loadFast, label %loadAccessor
; IR: br i1 %cj.loop.interior, label %scan.heap, label %scan.heap.fallback
; IR: inner:
; IR-NOT: @g_cjHeapRange
; IR-NOT: loadAccessor
; IR: call ptr addrspace(1) @CJ_MCC_LoadBarrierOnOopFieldPreloaded
; IR: inner.fallback:
; IR: call ptr addrspace(1) @CJ_MCC_ReadRefField
;
; ASM-LABEL: relocated_owner_nested_versioning:
; ASM: # %inner
; ASM-NOT: g_cjHeapRange
; ASM-NOT: __cj_heap_range_scan_slow
; ASM-NOT: jae
; ASM-NOT: jb
; ASM: movq 96(%r15),
; ASM: testq
; ASM-NEXT: jne
; ASM: shrq $16,
define void @relocated_owner_nested_versioning(ptr addrspace(1) %arr,
                                               ptr addrspace(1) %dst,
                                               i64 %n) gc "cangjie" {
outer.pre:
  br label %outer

outer:
  %outer.owner = phi ptr addrspace(1) [ %arr, %outer.pre ], [ %outer.reloc, %outer.latch ]
  %i = phi i64 [ 0, %outer.pre ], [ %i.next, %outer.latch ]
  br label %inner.pre

inner.pre:
  %outer.payload = getelementptr ptr, ptr addrspace(1) %outer.owner, i64 1
  %outer.slot = getelementptr inbounds ptr, ptr addrspace(1) %outer.payload, i64 %i
  %bodyi = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %outer.owner, ptr addrspace(1) %outer.slot)
  %xi.ptr = getelementptr inbounds double, ptr addrspace(1) %bodyi, i64 1
  %xi = load double, ptr addrspace(1) %xi.ptr, align 8
  br label %inner

inner:
  %owner = phi ptr addrspace(1) [ %outer.owner, %inner.pre ], [ %reloc, %inner ]
  %j = phi i64 [ 0, %inner.pre ], [ %j.next, %inner ]
  %payload = getelementptr ptr, ptr addrspace(1) %owner, i64 1
  %slot = getelementptr inbounds ptr, ptr addrspace(1) %payload, i64 %j
  %bodyj = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %owner, ptr addrspace(1) %slot)
  %xj.ptr = getelementptr inbounds double, ptr addrspace(1) %bodyj, i64 1
  %xj = load double, ptr addrspace(1) %xj.ptr, align 8
  %diff = fsub double %xi, %xj
  %dist = call double @llvm.sqrt.f64(double %diff)
  store double %dist, ptr addrspace(1) %dst, align 8
  %j.next = add nuw nsw i64 %j, 1
  %tok = call cangjiegccc token (...) @llvm.cj.gc.statepoint(i64 3, i32 0, ptr elementtype(void ()) @CJ_MCC_HandleSafepoint, i32 0, i32 0) [ "gc-live"(ptr addrspace(1) %owner) ]
  %reloc = call coldcc ptr addrspace(1) @llvm.cj.gc.relocate.p1(token %tok, i32 0, i32 0)
  %inner.done = icmp eq i64 %j.next, %n
  br i1 %inner.done, label %outer.latch, label %inner

outer.latch:
  %tok2 = call cangjiegccc token (...) @llvm.cj.gc.statepoint(i64 3, i32 0, ptr elementtype(void ()) @CJ_MCC_HandleSafepoint, i32 0, i32 0) [ "gc-live"(ptr addrspace(1) %reloc) ]
  %outer.reloc = call coldcc ptr addrspace(1) @llvm.cj.gc.relocate.p1(token %tok2, i32 0, i32 0)
  %i.next = add nuw nsw i64 %i, 1
  %outer.done = icmp eq i64 %i.next, %n
  br i1 %outer.done, label %exit, label %outer

exit:
  ret void
}

; Negative control 1: payload offset >= 64 bytes could cross the 64-byte
; interior margin, so it must NOT version on the shifted owner check.
; IR-LABEL: define void @negative_large_payload_offset(
; IR-NOT: scan.heap
; IR: loop:
; IR: @__cj_heap_range_scan_slow
define void @negative_large_payload_offset(ptr addrspace(1) %arr, i64 %n) gc "cangjie" {
entry:
  br label %loop

loop:
  %owner = phi ptr addrspace(1) [ %arr, %entry ], [ %reloc, %loop ]
  %i = phi i64 [ 0, %entry ], [ %next, %loop ]
  %payload = getelementptr i8, ptr addrspace(1) %owner, i64 64
  %slot = getelementptr inbounds ptr, ptr addrspace(1) %payload, i64 %i
  %v = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %owner, ptr addrspace(1) %slot)
  %tok = call cangjiegccc token (...) @llvm.cj.gc.statepoint(i64 3, i32 0, ptr elementtype(void ()) @CJ_MCC_HandleSafepoint, i32 0, i32 0) [ "gc-live"(ptr addrspace(1) %owner) ]
  %reloc = call coldcc ptr addrspace(1) @llvm.cj.gc.relocate.p1(token %tok, i32 0, i32 0)
  %next = add nuw nsw i64 %i, 1
  %done = icmp eq i64 %next, %n
  br i1 %done, label %exit, label %loop

exit:
  ret void
}

; Negative control 2: owner PHI updated to a DIFFERENT object on backedge must
; NOT version on the initial owner's heap domain.
; IR-LABEL: define void @negative_changing_owner(
; IR-NOT: scan.heap
; IR: loop:
; IR: @__cj_heap_range_scan_slow
define void @negative_changing_owner(ptr addrspace(1) %arr, i64 %n) gc "cangjie" {
entry:
  br label %loop

loop:
  %owner = phi ptr addrspace(1) [ %arr, %entry ], [ %v, %loop ]
  %i = phi i64 [ 0, %entry ], [ %next, %loop ]
  %payload = getelementptr ptr, ptr addrspace(1) %owner, i64 1
  %slot = getelementptr inbounds ptr, ptr addrspace(1) %payload, i64 %i
  %v = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %owner, ptr addrspace(1) %slot)
  %next = add nuw nsw i64 %i, 1
  %done = icmp eq i64 %next, %n
  br i1 %done, label %exit, label %loop

exit:
  ret void
}

; Negative control 3: a live-out token from an in-loop safepoint statepoint
; cannot be rewritten by formLCSSA (LCSSA skips token types), so cloning the
; loop would violate SSA dominance. Must NOT version the loop.
; IR-LABEL: define ptr addrspace(1) @negative_liveout_token(
; IR-NOT: scan.heap
; IR: loop:
; IR: @__cj_heap_range_scan_slow
define ptr addrspace(1) @negative_liveout_token(ptr addrspace(1) %arr, i64 %n) gc "cangjie" {
entry:
  br label %loop

loop:
  %owner = phi ptr addrspace(1) [ %arr, %entry ], [ %reloc, %loop ]
  %i = phi i64 [ 0, %entry ], [ %next, %loop ]
  %payload = getelementptr ptr, ptr addrspace(1) %owner, i64 1
  %slot = getelementptr inbounds ptr, ptr addrspace(1) %payload, i64 %i
  %v = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %owner, ptr addrspace(1) %slot)
  %tok = call cangjiegccc token (...) @llvm.cj.gc.statepoint(i64 3, i32 0, ptr elementtype(void ()) @CJ_MCC_HandleSafepoint, i32 0, i32 0) [ "gc-live"(ptr addrspace(1) %owner, ptr addrspace(1) %v) ]
  %reloc = call coldcc ptr addrspace(1) @llvm.cj.gc.relocate.p1(token %tok, i32 0, i32 0)
  %next = add nuw nsw i64 %i, 1
  %done = icmp eq i64 %next, %n
  br i1 %done, label %exit, label %loop

exit:
  %exit.v = call coldcc ptr addrspace(1) @llvm.cj.gc.relocate.p1(token %tok, i32 1, i32 1)
  ret ptr addrspace(1) %exit.v
}

declare void @CJ_MCC_HandleSafepoint() #0
declare double @llvm.sqrt.f64(double)
declare token @llvm.cj.gc.statepoint(...)
declare ptr addrspace(1) @llvm.cj.gc.relocate.p1(token, i32 immarg, i32 immarg)
declare ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1), ptr addrspace(1))
attributes #0 = { "gc-safepoint" }
