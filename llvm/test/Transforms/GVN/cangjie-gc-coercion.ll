; RUN: opt -passes=gvn -S %s | FileCheck %s

; Do not convert between integers and references of the Cangjie GC, whose address
; space is integral in the data layout.

target datalayout = "e-i64:64-p1:64:64"

; CHECK-LABEL: @int_to_reference(
; CHECK-NOT: inttoptr
; CHECK: load ptr addrspace(1)
define ptr addrspace(1) @int_to_reference(ptr %p, i64 %x) gc "cangjie" {
  store i64 %x, ptr %p, align 8
  %v = load ptr addrspace(1), ptr %p, align 8
  ret ptr addrspace(1) %v
}

; CHECK-LABEL: @reference_to_int(
; CHECK-NOT: ptrtoint
; CHECK: load i64
define i64 @reference_to_int(ptr %p, ptr addrspace(1) %x) gc "cangjie" {
  store ptr addrspace(1) %x, ptr %p, align 8
  %v = load i64, ptr %p, align 8
  ret i64 %v
}

; Null does not change when objects move.
; CHECK-LABEL: @zero_to_reference(
; CHECK-NOT: load
; CHECK: ret ptr addrspace(1) null
define ptr addrspace(1) @zero_to_reference(ptr %p) gc "cangjie" {
  store i64 0, ptr %p, align 8
  %v = load ptr addrspace(1), ptr %p, align 8
  ret ptr addrspace(1) %v
}

; CHECK-LABEL: @reference_to_reference(
; CHECK-NOT: load
; CHECK: ret ptr addrspace(1) %x
define ptr addrspace(1) @reference_to_reference(ptr %p, ptr addrspace(1) %x) gc "cangjie" {
  store ptr addrspace(1) %x, ptr %p, align 8
  %v = load ptr addrspace(1), ptr %p, align 8
  ret ptr addrspace(1) %v
}

; CHECK-LABEL: @int_to_reference_no_gc(
; CHECK: inttoptr i64 %x to ptr addrspace(1)
; CHECK-NOT: load
define ptr addrspace(1) @int_to_reference_no_gc(ptr %p, i64 %x) {
  store i64 %x, ptr %p, align 8
  %v = load ptr addrspace(1), ptr %p, align 8
  ret ptr addrspace(1) %v
}
