; RUN: llc -mtriple=x86_64-linux-gnu -stop-after=finalize-isel < %s | FileCheck %s
; RUN: llc -mtriple=x86_64-linux-gnu < %s | FileCheck %s --check-prefix=ASM --implicit-check-not=.Lstack_map.standard
;
; The direct location ends at its offset in a standard stack map. Only
; Cangjie keeps the raw frame index for alloca lookup after FI elimination.
; CHECK-LABEL: name: standard
; CHECK: STACKMAP 7, 0, 0, %stack.0.a, 0, 2, 42,
; CHECK-LABEL: name: managed
; CHECK: STATEPOINT 9, {{.*}}0, %stack.0.a, 0, 0, 2, 0,
;
; The two collectors must stay separate even within one module.
; ASM-LABEL: __LLVM_StackMaps:
; ASM: .quad standard
; ASM: .long 42
; ASM-LABEL: .Lstack_map.managed:

declare void @llvm.experimental.stackmap(i64, i32, ...)
declare void @callee()
declare token @llvm.experimental.gc.statepoint.p0(i64, i32, ptr, i32, i32, ...)

define void @standard() {
  %a = alloca i64
  call void (i64, i32, ...) @llvm.experimental.stackmap(i64 7, i32 0, ptr %a, i64 42)
  ret void
}

define void @managed() gc "cangjie" {
  %a = alloca ptr addrspace(1)
  store ptr addrspace(1) null, ptr %a
  call token (i64, i32, ptr, i32, i32, ...) @llvm.experimental.gc.statepoint.p0(i64 9, i32 0, ptr elementtype(void ()) @callee, i32 0, i32 0, i32 0, i32 0) ["gc-live" (ptr %a)]
  ret void
}
