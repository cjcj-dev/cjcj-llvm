; RUN: llc --cangjie-pipeline -cj-safepoint-outline=true -mtriple=aarch64-unknown-linux-gnu -filetype=obj < %s -o %t.o
; RUN: llvm-objdump -d %t.o | FileCheck %s --check-prefix=OBJ
; REQUIRES: aarch64-registered-target

@CJ_MCC_HandleSafepoint.CJStubGV = internal global void ()* @CJ_MCC_HandleSafepoint

declare token @llvm.cj.gc.statepoint(...)
declare void @CJ_MCC_HandleSafepoint() "gc-safepoint"

define void @poll() gc "cangjie" {
entry:
  %poll = call cangjiegccc token (...) @llvm.cj.gc.statepoint(i64 3, i32 0, void ()* @CJ_MCC_HandleSafepoint, i32 0, i32 0)
  ret void
}

; The outline stub must test ThreadLocalData::PollBit, which is bit zero.
; OBJ: 37000049      tbnz w9, #0, 0x
; OBJ-NOT: b7000049
