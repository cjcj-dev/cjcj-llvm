; RUN: llc -mtriple=aarch64-unknown-linux-gnu -relocation-model=pic -O0 < %s | FileCheck %s --implicit-check-not=__LLVM_StackMaps --implicit-check-not=stack_map.throwImplicitException:
; RUN: llc -mtriple=aarch64-unknown-linux-gnu -relocation-model=pic -O2 < %s | FileCheck %s --implicit-check-not=__LLVM_StackMaps --implicit-check-not=stack_map.throwImplicitException:
; RUN: llc -mtriple=arm64-apple-darwin -relocation-model=pic -O0 < %s | FileCheck %s --implicit-check-not=__LLVM_StackMaps --implicit-check-not=stack_map.throwImplicitException:
; RUN: llc -mtriple=arm64-apple-darwin -relocation-model=pic -O2 < %s | FileCheck %s --implicit-check-not=__LLVM_StackMaps --implicit-check-not=stack_map.throwImplicitException:
; RUN: llc -mtriple=aarch64-w64-windows-gnu -relocation-model=pic -O0 < %s | FileCheck %s --implicit-check-not=__LLVM_StackMaps --implicit-check-not=stack_map.throwImplicitException:
; RUN: llc -mtriple=aarch64-w64-windows-gnu -relocation-model=pic -O2 < %s | FileCheck %s --implicit-check-not=__LLVM_StackMaps --implicit-check-not=stack_map.throwImplicitException:
; RUN: llc -mtriple=aarch64-unknown-linux-gnu -relocation-model=pic -O0 -filetype=obj < %s -o %t.O0.o
; RUN: llvm-readobj -S -r %t.O0.o | FileCheck %s --check-prefix=OBJ --implicit-check-not=llvm_stackmaps
; RUN: llc -mtriple=aarch64-unknown-linux-gnu -relocation-model=pic -O2 -filetype=obj < %s -o %t.O2.o
; RUN: llvm-readobj -S -r %t.O2.o | FileCheck %s --check-prefix=OBJ --implicit-check-not=llvm_stackmaps

; The C-ABI wrapper of a @C function has no gc. Its call through CJ_MCC_N2CStub
; is an ordinary call, not a statepoint, and must not reach the standard stack
; map: that section holds an absolute address of the wrapper.

; CHECK-LABEL: {{^_?}}throwImplicitException:
; CHECK: CJ_MCC_N2CStub
; CHECK: stack_map.{{_?}}throwImplicitException.managed:

; OBJ-DAG: Name: cjmeta_stackmap
; OBJ-DAG: Name: cjmeta_funcmap3

@throwImplicitException.managed.CJStubGV = internal global ptr @throwImplicitException.managed

declare void @CJ_MCC_N2CStub(...)
declare void @callee()
declare token @llvm.experimental.gc.statepoint.p0(i64, i32, ptr, i32, i32, ...)

define internal void @throwImplicitException.managed(i64 %id, ptr %args) noinline "c2cj" "cfunc" gc "cangjie" {
  %a = alloca ptr addrspace(1)
  store ptr addrspace(1) null, ptr %a
  call token (i64, i32, ptr, i32, i32, ...) @llvm.experimental.gc.statepoint.p0(i64 9, i32 0, ptr elementtype(void ()) @callee, i32 0, i32 0, i32 0, i32 0) ["gc-live" (ptr %a)]
  ret void
}

define void @throwImplicitException(i64 %id, ptr %args) "cfunc" "cjstub" {
  call void @throwImplicitException.managed(i64 %id, ptr %args)
  ret void
}

!llvm.module.flags = !{!0}
!0 = !{i32 1, !"Cangjie_PACKAGE_ID", !"test"}
