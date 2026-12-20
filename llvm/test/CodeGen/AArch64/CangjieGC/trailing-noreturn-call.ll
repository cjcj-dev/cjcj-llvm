; RUN: llc --cangjie-pipeline -mtriple=aarch64-unknown-linux-gnu -O0 < %s | FileCheck %s
; REQUIRES: aarch64-registered-target

declare void @CJ_MCC_ThrowException() noreturn
declare token @llvm.cj.gc.statepoint(...)

define void @managed_throw() gc "cangjie" {
entry:
  %throw = call cangjiegccc token (...) @llvm.cj.gc.statepoint(i64 0, i32 0, void ()* @CJ_MCC_ThrowException, i32 0, i32 0)
  unreachable
}

; Keep the return address of the noreturn call inside the managed function.
; CHECK-LABEL: managed_throw:
; CHECK: bl CJ_MCC_ThrowException
; CHECK-NEXT: .Ltmp{{[0-9]+}}:
; CHECK-NEXT: brk #0x1
; CHECK-NEXT: .Lfunc_end0:
