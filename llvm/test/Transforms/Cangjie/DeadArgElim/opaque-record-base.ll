; RUN: opt -opaque-pointers -passes=deadargelim --cangjie-pipeline -S %s | FileCheck %s

; The callee's argument is surveyed after the caller. The record's base has
; no SSA use, but the callee may still make the forwarded record live.
; CHECK-LABEL: define internal void @forward(
; CHECK-SAME: ptr addrspace(1) %record, ptr addrspace(1) %base) #[[MUT:[0-9]+]]
define internal void @forward(ptr addrspace(1) %record, ptr addrspace(1) %base) "record_mut" {
  call void @use(ptr addrspace(1) %record)
  ret void
}

define internal void @use(ptr addrspace(1) %record) {
  store i32 1, ptr addrspace(1) %record
  ret void
}

; CHECK-LABEL: define internal void @dead(i32 %value) {
define internal void @dead(ptr addrspace(1) %record, ptr addrspace(1) %base, i32 %value) "record_mut" {
  call void @consume(i32 %value)
  ret void
}

declare void @consume(i32)
; CHECK: attributes #[[MUT]] = { "record_mut" }
