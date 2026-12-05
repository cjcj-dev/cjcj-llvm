; RUN: opt -opaque-pointers -mtriple=wasm32-unknown-wasi -passes=cj-simple-opt -S %s | FileCheck %s
; RUN: opt -opaque-pointers -mtriple=armv7-linux-gnueabihf -passes=cj-simple-opt -S %s | FileCheck %s

target datalayout = "e-p:32:32-i64:64"
declare ptr addrspace(1) @CJ_MCC_NewArray(ptr, i64, i64)

define i64 @one_pointer(ptr %ti) {
; CHECK-LABEL: @one_pointer(
; CHECK: ret i64 %value
  %a = call ptr addrspace(1) @CJ_MCC_NewArray(ptr %ti, i64 1024, i64 0)
  %slot = getelementptr ptr, ptr addrspace(1) %a, i32 1
  %value = load i64, ptr addrspace(1) %slot, align 4
  ret i64 %value
}

define i64 @two_pointers(ptr %ti) {
; CHECK-LABEL: @two_pointers(
; CHECK: ret i64 1024
  %a = call ptr addrspace(1) @CJ_MCC_NewArray(ptr %ti, i64 1024, i64 0)
  %slot = getelementptr ptr, ptr addrspace(1) %a, i32 2
  %value = load i64, ptr addrspace(1) %slot
  ret i64 %value
}
