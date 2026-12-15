; RUN: llvm-as %s -o - | llvm-dis | FileCheck %s --check-prefix=STORE
; RUN: llvm-as %s -o - | llc --cangjie-pipeline -mtriple=x86_64-unknown-linux-gnu -o - | FileCheck %s --check-prefix=ASM
;
; Verify store cj_strength(N) survives bitcode round-trip and lowers directly
; in CJBarrierLowering without CJGCInstrReplace/CJGCInstrRestore:
; - cj_strength(2) (NoKeepAlive) -> CJ_MCC_StoreBarrierOnHeapFieldNoKeepAlive + CJ_MCC_WriteRefField_Weak
; - cj_strength(1) (Strong)      -> CJ_MCC_StoreBarrierOnHeapField + CJ_MCC_WriteRefField_Strong
; - Unknown strength stays a cj.gcwrite.ref intrinsic -> CJ_MCC_WriteRefField

; STORE-LABEL: define void @weak(
; STORE: store cj_strength(2) i8 addrspace(1)* %value
; ASM-LABEL: weak:
; ASM-DAG: CJ_MCC_StoreBarrierOnHeapFieldNoKeepAlive
; ASM-DAG: CJ_MCC_WriteRefField_Weak
define void @weak(i8 addrspace(1)* %value, i8 addrspace(1)* %base) gc "cangjie" {
  %slot = bitcast i8 addrspace(1)* %base to i8 addrspace(1)* addrspace(1)*
  store cj_strength(2) i8 addrspace(1)* %value, i8 addrspace(1)* addrspace(1)* %slot, align 8
  ret void
}

; STORE-LABEL: define void @strong(
; STORE: store cj_strength(1) i8 addrspace(1)* %value
; ASM-LABEL: strong:
; ASM-DAG: __cj_store_barrier_medium_slow
; ASM-DAG: CJ_MCC_WriteRefField_Strong
define void @strong(i8 addrspace(1)* %value, i8 addrspace(1)* %base) gc "cangjie" {
  %slot = bitcast i8 addrspace(1)* %base to i8 addrspace(1)* addrspace(1)*
  store cj_strength(1) i8 addrspace(1)* %value, i8 addrspace(1)* addrspace(1)* %slot, align 8
  ret void
}

; STORE-LABEL: define void @unknown_intrinsic(
; STORE: call void {{.*}}@llvm.cj.gcwrite.ref(
; ASM-LABEL: unknown_intrinsic:
; ASM: CJ_MCC_WriteRefField{{(@PLT)?$}}
define void @unknown_intrinsic(i8 addrspace(1)* %value, i8 addrspace(1)* %base) gc "cangjie" {
  %slot = bitcast i8 addrspace(1)* %base to i8 addrspace(1)* addrspace(1)*
  call void (i8 addrspace(1)*, i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)*, ...) @llvm.cj.gcwrite.ref(i8 addrspace(1)* %value, i8 addrspace(1)* %base, i8 addrspace(1)* addrspace(1)* %slot)
  ret void
}

declare void @llvm.cj.gcwrite.ref(i8 addrspace(1)*, i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)*, ...)
