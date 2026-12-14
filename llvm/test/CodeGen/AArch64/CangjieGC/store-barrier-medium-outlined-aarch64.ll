; RUN: llc --cangjie-pipeline -mtriple=aarch64-unknown-linux-gnu < %s | FileCheck %s --check-prefix=ASM-AARCH64

target triple = "aarch64-unknown-linux-gnu"

declare void @llvm.cj.gcwrite.ref(i8 addrspace(1)*, i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)*, ...)

; Caller deliberately omits frame-pointer attribute: outlined helper must still
; emit x29 frame + [x29, #-8] start-PC slot, omit return-poll safepoints, and
; tail-branch into CJ_MCC_StoreBarrierOnHeapField.
define void @hot_store_no_fp_attr(i8 addrspace(1)* %base, i8 addrspace(1)* %val) gc "cangjie" {
entry:
  %f0 = getelementptr i8, i8 addrspace(1)* %base, i64 8
  %s0 = bitcast i8 addrspace(1)* %f0 to i8 addrspace(1)* addrspace(1)*
  call void (i8 addrspace(1)*, i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)*, ...) @llvm.cj.gcwrite.ref(i8 addrspace(1)* %val, i8 addrspace(1)* %base, i8 addrspace(1)* addrspace(1)* %s0, i32 1)
  ret void
}

; ASM-AARCH64-LABEL: __cj_store_barrier_medium_slow:
; ASM-AARCH64: stp x29, x30,
; ASM-AARCH64: add x29, sp,
; ASM-AARCH64: adr x9, .Lfunc_begin
; ASM-AARCH64: stur x9, [x29, #-8]
; ASM-AARCH64-NOT: CJ_MCC_HandleSafepoint
; ASM-AARCH64-NOT: CJ_MCC_ReturnPoll
; ASM-AARCH64: ldp x29, x30,
; ASM-AARCH64: add sp, sp,
; ASM-AARCH64-NEXT: ret
; ASM-AARCH64: b CJ_MCC_StoreBarrierOnHeapField
