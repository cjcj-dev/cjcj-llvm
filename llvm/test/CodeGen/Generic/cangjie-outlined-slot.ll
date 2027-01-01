; REQUIRES: x86-registered-target, aarch64-registered-target
; RUN: opt -passes=globaldce %s -o %t.bc
; RUN: llc -mtriple=x86_64-w64-mingw32 -filetype=obj %t.bc -o - | llvm-nm - | FileCheck %s
; RUN: llc -mtriple=aarch64-linux-gnu -filetype=obj %t.bc -o - | llvm-nm - | FileCheck %s

; Already outlined IR has no managed caller from which to recover the slot.
; CHECK-DAG: U CJ_MCC_HandleSafepoint{{$}}
; CHECK-DAG: d CJ_MCC_HandleSafepoint.CJStubGV
@CJ_MCC_HandleSafepoint.CJStubGV = internal global ptr @CJ_MCC_HandleSafepoint
declare void @CJ_MCC_HandleSafepoint() nonlazybind

define void @CJ_Safepoint_Stub() naked {
  call void @CJ_MCC_HandleSafepoint()
  ret void
}
