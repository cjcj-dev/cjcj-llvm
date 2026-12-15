; RUN: opt --opaque-pointers -cangjie-pipeline -passes='sroa,verify' -S < %s | FileCheck %s
;
; Under the Cangjie pipeline, SROA recurses through ArrayType in
; extractGCPtrOffsets, getInnerTys, and constructPackedSubStruct so structs
; holding primitive arrays, byte arrays, GC-pointer arrays, or mixed
; array + GC-pointer fields can all be sliced/promoted while preserving valid
; GC pointer types.

%Prim = type { i64, [4 x i32] }
%Nested = type { double, [2 x [2 x i64]] }
%RefArr = type { i64, [2 x ptr addrspace(1)] }
%Carrier = type { i64, [16 x i8] }

; CHECK-LABEL: @prim_array(
; CHECK-NOT: alloca
; CHECK: ret i32 %x
define i32 @prim_array(i32 %x) {
entry:
  %a = alloca %Prim, align 8
  %p = getelementptr inbounds %Prim, ptr %a, i64 0, i32 1, i64 2
  store i32 %x, ptr %p, align 4
  %v = load i32, ptr %p, align 4
  ret i32 %v
}

; CHECK-LABEL: @nested_prim_array(
; CHECK-NOT: alloca
; CHECK: ret i64 %x
define i64 @nested_prim_array(i64 %x) {
entry:
  %a = alloca %Nested, align 8
  %p = getelementptr inbounds %Nested, ptr %a, i64 0, i32 1, i64 1, i64 0
  store i64 %x, ptr %p, align 8
  %v = load i64, ptr %p, align 8
  ret i64 %v
}

; CHECK-LABEL: @ref_array(
; CHECK-NOT: alloca
; CHECK: ret ptr addrspace(1) %x
define ptr addrspace(1) @ref_array(ptr addrspace(1) %x) {
entry:
  %a = alloca %RefArr, align 8
  %p = getelementptr inbounds %RefArr, ptr %a, i64 0, i32 1, i64 1
  store ptr addrspace(1) %x, ptr %p, align 8
  %v = load ptr addrspace(1), ptr %p, align 8
  ret ptr addrspace(1) %v
}

; CHECK-LABEL: @i8_carrier(
; CHECK-NOT: alloca
; CHECK: ret i64 %x
define i64 @i8_carrier(i64 %x) {
entry:
  %a = alloca %Carrier, align 8
  %p = getelementptr inbounds %Carrier, ptr %a, i64 0, i32 1, i64 8
  store i64 %x, ptr %p, align 8
  %v = load i64, ptr %p, align 8
  ret i64 %v
}

; Mixed structs: a ref-free array next to a GC pointer. getInnerTys recurses
; through ArrayType to build exact packed sub-structs with preserved GC refs.
%MixedA = type { [4 x i32], ptr addrspace(1) }
%MixedB = type { ptr addrspace(1), [4 x i32] }

declare void @llvm.memcpy.p0.p0.i64(ptr, ptr, i64, i1)

; Slice [8, 24): array tail + GC pointer -> packed sub-struct <{ [2 x i32], ptr addrspace(1) }>.
; CHECK-LABEL: @mixed_a(
; CHECK-NOT: alloca %MixedA
; CHECK: load ptr addrspace(1),
; CHECK: ret ptr addrspace(1)
define ptr addrspace(1) @mixed_a(ptr %src, ptr addrspace(1) %x) {
entry:
  %a = alloca %MixedA, align 8
  %p0 = getelementptr inbounds %MixedA, ptr %a, i64 0, i32 0, i64 0
  store i64 0, ptr %p0, align 8
  %p8 = getelementptr inbounds %MixedA, ptr %a, i64 0, i32 0, i64 2
  call void @llvm.memcpy.p0.p0.i64(ptr align 8 %p8, ptr align 8 %src, i64 16, i1 false)
  %pr = getelementptr inbounds %MixedA, ptr %a, i64 0, i32 1
  %v = load ptr addrspace(1), ptr %pr, align 8
  ret ptr addrspace(1) %v
}

; Slice [0, 12): GC pointer + array head -> packed sub-struct <{ ptr addrspace(1), i32 }>.
; CHECK-LABEL: @mixed_b(
; CHECK-NOT: alloca %MixedB
; CHECK: load ptr addrspace(1),
; CHECK: ret ptr addrspace(1)
define ptr addrspace(1) @mixed_b(ptr %src) {
entry:
  %a = alloca %MixedB, align 8
  call void @llvm.memcpy.p0.p0.i64(ptr align 8 %a, ptr align 8 %src, i64 12, i1 false)
  %p12 = getelementptr inbounds %MixedB, ptr %a, i64 0, i32 1, i64 1
  store i32 0, ptr %p12, align 4
  %p16 = getelementptr inbounds %MixedB, ptr %a, i64 0, i32 1, i64 2
  store i64 0, ptr %p16, align 8
  %v = load ptr addrspace(1), ptr %a, align 8
  ret ptr addrspace(1) %v
}
