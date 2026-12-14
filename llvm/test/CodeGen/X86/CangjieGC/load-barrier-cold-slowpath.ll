; RUN: llc --cangjie-pipeline -O2 -verify-machineinstrs -print-after=cj-barrier-lowering -print-module-scope -o /dev/null %s 2>&1 | FileCheck %s --check-prefix=IR
; RUN: llc --cangjie-pipeline -O2 -verify-machineinstrs -o - %s | FileCheck %s --check-prefix=ASM
; RUN: sed 's/store double/store volatile double/' %s | llc --cangjie-pipeline -O2 -verify-machineinstrs -print-after=cj-barrier-lowering -o /dev/null 2>&1 | FileCheck %s --check-prefix=NOVERSION

target triple = "x86_64-unknown-linux-gnu"

; Scalar-writing unrolled loop with multiple reference reads on the same
; loop-invariant payload (even when dominated by an outer read on the same
; payload) must:
;  1) Version the inner loop on a preheader interior check (no per-iteration
;     cj.inheap.known or g_cjHeapRange inside the hot loop).
;  2) Mark CJ_MCC_LoadBarrierOnOopFieldPreloaded (and fallback CJ_MCC_ReadRefField)
;     with Attribute::Cold.
;  3) Place gcNoMarked (shrq $16) as straight-line fallthrough after testq,
;     outlining the slow-path call out of the hot loop in x86_64 assembly.
;
; IR-LABEL: define double @scalar_store_unrolled_scan(
; IR: br i1 %cj.loop.interior, label %scan.heap, label %scan.heap.fallback
; IR: scan.heap:
; IR: %cj.loadbadmask.loop.init = load
; IR: loop:
; IR-NOT: cj.inheap.known
; IR-NOT: @g_cjHeapRange
; IR-NOT: loadAccessor
; IR: call ptr addrspace(1) @CJ_MCC_LoadBarrierOnOopFieldPreloaded({{.*}}) #[[COLD:[0-9]+]]
; IR: call ptr addrspace(1) @CJ_MCC_LoadBarrierOnOopFieldPreloaded({{.*}}) #[[COLD]]
; IR: loop.fallback:
; IR: call ptr addrspace(1) @CJ_MCC_ReadRefField({{.*}}) #[[COLD]]
; IR: call ptr addrspace(1) @CJ_MCC_ReadRefField({{.*}}) #[[COLD]]
;
; ASM-LABEL: scalar_store_unrolled_scan:
; ASM: # %loop
; ASM-NOT: callq CJ_MCC_LoadBarrierOnOopFieldPreloaded
; ASM: testq
; ASM-NEXT: jne [[SLOW1:\.LBB[0-9_]+]]
; ASM-NOT: callq CJ_MCC_LoadBarrierOnOopFieldPreloaded
; ASM: shrq $16,
; ASM-NOT: callq CJ_MCC_LoadBarrierOnOopFieldPreloaded
; ASM: testq
; ASM-NEXT: jne [[SLOW2:\.LBB[0-9_]+]]
; ASM-NOT: callq CJ_MCC_LoadBarrierOnOopFieldPreloaded
; ASM: shrq $16,
; ASM: [[SLOW1]]:
; ASM: callq CJ_MCC_LoadBarrierOnOopFieldPreloaded
; ASM: [[SLOW2]]:
; ASM: callq CJ_MCC_LoadBarrierOnOopFieldPreloaded
;
; NOVERSION-LABEL: define double @scalar_store_unrolled_scan(
; NOVERSION-NOT: scan.heap
; NOVERSION: loop:
; NOVERSION: br i1 %cj.inheap.known, label %loadFast
define double @scalar_store_unrolled_scan(ptr addrspace(1) %owner,
                                          ptr addrspace(1) %payload,
                                          ptr addrspace(1) %dst,
                                          i64 %n) gc "cangjie" {
entry:
  ; Outer dominating read of the same payload (like float-mm rInitmatrix -> rInnerproduct).
  %outer_slot = getelementptr inbounds ptr, ptr addrspace(1) %payload, i64 0
  %outer_ref = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %owner, ptr addrspace(1) %outer_slot)
  %init_ptr = getelementptr inbounds double, ptr addrspace(1) %outer_ref, i64 1
  %init = load double, ptr addrspace(1) %init_ptr, align 8
  br label %loop

loop:
  %i = phi i64 [ 0, %entry ], [ %next2, %step2 ]
  %acc = phi double [ %init, %entry ], [ %sum2, %step2 ]
  %slot1 = getelementptr inbounds ptr, ptr addrspace(1) %payload, i64 %i
  %ref1 = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %owner, ptr addrspace(1) %slot1)
  %dp1 = getelementptr inbounds double, ptr addrspace(1) %ref1, i64 1
  %v1 = load double, ptr addrspace(1) %dp1, align 8
  %sum1 = fadd double %acc, %v1
  store double %sum1, ptr addrspace(1) %dst, align 8
  %next1 = add nuw nsw i64 %i, 1
  %done1 = icmp eq i64 %next1, %n
  br i1 %done1, label %exit, label %step2

step2:
  %slot2 = getelementptr inbounds ptr, ptr addrspace(1) %payload, i64 %next1
  %ref2 = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %owner, ptr addrspace(1) %slot2)
  %dp2 = getelementptr inbounds double, ptr addrspace(1) %ref2, i64 1
  %v2 = load double, ptr addrspace(1) %dp2, align 8
  %sum2 = fadd double %sum1, %v2
  store double %sum2, ptr addrspace(1) %dst, align 8
  %next2 = add nuw nsw i64 %i, 2
  %done2 = icmp eq i64 %next2, %n
  br i1 %done2, label %exit, label %loop

exit:
  %res = phi double [ %sum1, %loop ], [ %sum2, %step2 ]
  ret double %res
}

; Weak read barrier slow path must also carry Attribute::Cold.
; IR-LABEL: define ptr addrspace(1) @weak_read_cold(
; IR: call ptr addrspace(1) @CJ_MCC_LoadBarrierOnWeakOopFieldPreloaded({{.*}}) #[[COLD]]
; IR: attributes #[[COLD]] = { cold }
define ptr addrspace(1) @weak_read_cold(ptr addrspace(1) %owner,
                                        ptr addrspace(1) %slot) gc "cangjie" {
entry:
  %r = call ptr addrspace(1) @llvm.cj.gcread.weakref(ptr addrspace(1) %owner, ptr addrspace(1) %slot), !cj.heap.slot !0
  ret ptr addrspace(1) %r
}

declare ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1), ptr addrspace(1))
declare ptr addrspace(1) @llvm.cj.gcread.weakref(ptr addrspace(1), ptr addrspace(1))
!0 = !{}
