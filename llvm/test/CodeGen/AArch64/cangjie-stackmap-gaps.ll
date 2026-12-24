; RUN: llc -O2 -mtriple=aarch64-unknown-linux-gnu -cj-stack-grow=false %s -o - | FileCheck %s
; RUN: llc -O2 -mtriple=arm64-apple-darwin -cj-stack-grow=false %s -o - | FileCheck %s

; Verify that every Cangjie runtime/stub call lowering on AArch64 records
; exactly one stackmap row (never dropped when LineNumber == 0, never
; double-recorded for statepoint calls, and never recorded for tail calls).

@cfn.CJStubGV = internal global ptr @cfn

declare void @CJ_MCC_StackCheck() "cj-stack-check"
declare void @CJ_MCC_ThrowException(ptr addrspace(1)) noreturn
declare void @CJ_MRT_PreInitializePackage(ptr)
declare void @CJ_MCC_C2NStub(...)
declare void @cfn() "cj2c"
declare void @callee()
declare token @llvm.cj.gc.statepoint(i64 immarg, i32 immarg, ptr, i32 immarg, i32 immarg, ...)
declare token @llvm.experimental.gc.statepoint.p0(i64 immarg, i32 immarg, ptr, i32 immarg, i32 immarg, ...)

; 1. emitStackOverflowCall (-cj-stack-grow=false): recordCJEmptyStackMap.
define void @sofe_test() "frame-pointer"="all" gc "cangjie" {
; CHECK-LABEL: {{^_?}}sofe_test:
; CHECK:       bl {{_?}}CJ_MCC_ThrowStackOverflowError
; CHECK-NEXT:  [[L_SOFE:.*tmp[0-9]+]]:
; CHECK-NEXT:  {{.*}}stack.check.end
entry:
  %buf = alloca [64 x i8], align 16
  store volatile i8 0, ptr %buf
  %tok = call cangjiegccc token (i64, i32, ptr, i32, i32, ...) @llvm.cj.gc.statepoint(i64 5, i32 0, ptr elementtype(void ()) @CJ_MCC_StackCheck, i32 0, i32 0)
  %call = call token (i64, i32, ptr, i32, i32, ...) @llvm.experimental.gc.statepoint.p0(i64 123, i32 0, ptr elementtype(void ()) @callee, i32 0, i32 0, i32 0, i32 0)
  ret void
}

; 2. emitCJThrowException: plain call with no debug info -> 1 stackmap item.
define void @throw_plain(ptr addrspace(1) %e) gc "cangjie" {
; CHECK-LABEL: {{^_?}}throw_plain:
; CHECK:       bl {{_?}}CJ_MCC_ThrowException
; CHECK-NEXT:  [[L_THROW_PLAIN:.*tmp[0-9]+]]:
entry:
  call void @CJ_MCC_ThrowException(ptr addrspace(1) %e)
  unreachable
}

; 3. emitCJThrowException: statepoint call -> exactly 1 stackmap item (no duplicate).
define void @throw_statepoint(ptr addrspace(1) %e) gc "cangjie" {
; CHECK-LABEL: {{^_?}}throw_statepoint:
; CHECK:       bl {{_?}}CJ_MCC_ThrowException
; CHECK-NEXT:  [[L_THROW_SP:.*tmp[0-9]+]]:
entry:
  %tok = call token (i64, i32, ptr, i32, i32, ...) @llvm.experimental.gc.statepoint.p0(i64 10, i32 0, ptr elementtype(void (ptr addrspace(1))) @CJ_MCC_ThrowException, i32 1, i32 0, ptr addrspace(1) %e, i32 0, i32 0)
  unreachable
}

; 4. emitMetadataAddress: plain call with no debug info -> 1 callsite row (+ return poll).
define void @preinit_plain() gc "cangjie" {
; CHECK-LABEL: {{^_?}}preinit_plain:
; CHECK:       bl {{_?}}CJ_MRT_PreInitializePackage
; CHECK-NEXT:  [[L_PREINIT_PLAIN:.*tmp[0-9]+]]:
entry:
  call void @CJ_MRT_PreInitializePackage(ptr null)
  ret void
}

; 5. emitMetadataAddress: statepoint call -> exactly 1 callsite row (+ return poll).
define void @preinit_statepoint() gc "cangjie" {
; CHECK-LABEL: {{^_?}}preinit_statepoint:
; CHECK:       bl {{_?}}CJ_MRT_PreInitializePackage
; CHECK-NEXT:  [[L_PREINIT_SP:.*tmp[0-9]+]]:
entry:
  %tok = call token (i64, i32, ptr, i32, i32, ...) @llvm.experimental.gc.statepoint.p0(i64 11, i32 0, ptr elementtype(void (ptr)) @CJ_MRT_PreInitializePackage, i32 1, i32 0, ptr null, i32 0, i32 0)
  ret void
}

; 6. emitCangjieCallStubInstImpl: non-statepoint non-tail cj2c call -> 1 callsite row (+ return poll).
define void @c2n_plain() gc "cangjie" {
; CHECK-LABEL: {{^_?}}c2n_plain:
; CHECK:       bl {{_?}}CJ_MCC_C2NStub
; CHECK-NEXT:  [[L_C2N_PLAIN:.*tmp[0-9]+]]:
entry:
  call void @cfn()
  ret void
}

; 7. emitCangjieCallStubInstImpl: non-statepoint tail cj2c call -> 0 callsite rows.
define void @c2n_tail() gc "cangjie" {
; CHECK-LABEL: {{^_?}}c2n_tail:
; CHECK:       b {{_?}}CJ_MCC_C2NStub
; CHECK-NOT:   tmp{{[0-9]+}}:
entry:
  tail call void @cfn()
  ret void
}

; Verify stackmap tables.
; CHECK-LABEL: stack_map.{{_?}}sofe_test:
; CHECK:       [[L_SOFE]]-{{_?}}sofe_test
; CHECK-LABEL: stack_map.{{_?}}throw_plain:
; CHECK:       StackMapItem nums:1
; CHECK:       [[L_THROW_PLAIN]]-{{_?}}throw_plain
; CHECK-LABEL: stack_map.{{_?}}throw_statepoint:
; CHECK:       StackMapItem nums:1
; CHECK:       [[L_THROW_SP]]-{{_?}}throw_statepoint
; CHECK-LABEL: stack_map.{{_?}}preinit_plain:
; CHECK:       StackMapItem nums:2
; CHECK:       [[L_PREINIT_PLAIN]]-{{_?}}preinit_plain
; CHECK-LABEL: stack_map.{{_?}}preinit_statepoint:
; CHECK:       StackMapItem nums:2
; CHECK:       [[L_PREINIT_SP]]-{{_?}}preinit_statepoint
; CHECK-LABEL: stack_map.{{_?}}c2n_plain:
; CHECK:       StackMapItem nums:2
; CHECK:       [[L_C2N_PLAIN]]-{{_?}}c2n_plain
; CHECK-NOT:   stack_map.{{_?}}c2n_tail:

!llvm.module.flags = !{!0}
!0 = !{i32 2, !"Cangjie_PACKAGE_ID", !"test"}
