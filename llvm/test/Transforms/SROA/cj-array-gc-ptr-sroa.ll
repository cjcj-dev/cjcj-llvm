; RUN: opt --opaque-pointers -cangjie-pipeline -passes='sroa,verify' -S < %s | FileCheck %s
;
; Verify Cangjie SROA recurses through ArrayType for GC pointer offset
; extraction and packed sub-struct construction:
; 1. Struct containing [N x i8] scalarizes cleanly.
; 2. Struct mixing [2 x ptr addrspace(1)] and [4 x i64] with a GC pointer
;    scalarizes cleanly with preserved ptr addrspace(1) types.
; 3. Cross-element slice of [2 x { i64, ptr addrspace(1) }] builds an exact
;    packed sub-struct preserving the GC pointer type.
; 4. Oversized GC-pointer array [2048 x ptr addrspace(1)] safely bails out
;    under MaxCJGCPtrOffsets, while a large ref-free [2048 x i64] still
;    scalarizes in O(1) GC-offset checks.

%ByteStruct = type { i32, [12 x i8], i64 }
%MixedRefAndI64 = type { [2 x ptr addrspace(1)], [4 x i64], ptr addrspace(1) }
%MixedArrayAndRef = type { [4 x i32], ptr addrspace(1) }
%Elem = type { i64, ptr addrspace(1) }
%HugeRefArr = type { [2048 x ptr addrspace(1)] }
%HugePrimArr = type { [2048 x i64] }
%ZeroLenRefArr = type { [0 x ptr addrspace(1)], i64 }

declare void @llvm.memcpy.p0.p0.i64(ptr, ptr, i64, i1)
declare void @use_pair(ptr addrspace(1), i64)

; CHECK-LABEL: @byte_array_struct(
; CHECK-NOT: alloca
; CHECK: %[[ADD:.*]] = add i64 %v, 1
; CHECK: ret i64 %[[ADD]]
define i64 @byte_array_struct(i64 %v) gc "cangjie" {
entry:
  %a = alloca %ByteStruct, align 8
  %p = getelementptr inbounds %ByteStruct, ptr %a, i64 0, i32 1, i64 4
  store i64 %v, ptr %p, align 4
  %ld = load i64, ptr %p, align 4
  %r = add i64 %ld, 1
  ret i64 %r
}

; CHECK-LABEL: @mixed_ref_and_i64_arrays(
; CHECK-NOT: alloca
; CHECK: call void @use_pair(ptr addrspace(1) %r1, i64 %n)
; CHECK: ret ptr addrspace(1) %r0
define ptr addrspace(1) @mixed_ref_and_i64_arrays(ptr addrspace(1) %r0, ptr addrspace(1) %r1, i64 %n) gc "cangjie" {
entry:
  %a = alloca %MixedRefAndI64, align 8
  %p0 = getelementptr inbounds %MixedRefAndI64, ptr %a, i64 0, i32 0, i64 0
  store ptr addrspace(1) %r0, ptr %p0, align 8
  %p1 = getelementptr inbounds %MixedRefAndI64, ptr %a, i64 0, i32 0, i64 1
  store ptr addrspace(1) %r1, ptr %p1, align 8
  %pi = getelementptr inbounds %MixedRefAndI64, ptr %a, i64 0, i32 1, i64 3
  store i64 %n, ptr %pi, align 8
  %v1 = load ptr addrspace(1), ptr %p1, align 8
  %vi = load i64, ptr %pi, align 8
  call void @use_pair(ptr addrspace(1) %v1, i64 %vi)
  %v0 = load ptr addrspace(1), ptr %p0, align 8
  ret ptr addrspace(1) %v0
}

; Cross-element slice [8, 24) of [2 x { i64, ptr addrspace(1) }] spans
; element 0's ptr addrspace(1) and element 1's i64; SROA builds a packed
; sub-struct and then promotes the GC pointer cleanly to SSA.
; CHECK-LABEL: @cross_array_elem_gc_slice(
; CHECK-NOT: alloca
; CHECK: load ptr addrspace(1), ptr %src, align 8
; CHECK: ret ptr addrspace(1)
define ptr addrspace(1) @cross_array_elem_gc_slice(ptr %src, ptr addrspace(1) %r) gc "cangjie" {
entry:
  %a = alloca [2 x %Elem], align 8
  %p0 = getelementptr inbounds [2 x %Elem], ptr %a, i64 0, i64 0, i32 0
  store i64 7, ptr %p0, align 8
  %p8 = getelementptr inbounds [2 x %Elem], ptr %a, i64 0, i64 0, i32 1
  call void @llvm.memcpy.p0.p0.i64(ptr align 8 %p8, ptr align 8 %src, i64 16, i1 false)
  %p24 = getelementptr inbounds [2 x %Elem], ptr %a, i64 0, i64 1, i32 1
  store ptr addrspace(1) %r, ptr %p24, align 8
  %v = load ptr addrspace(1), ptr %p8, align 8
  ret ptr addrspace(1) %v
}

; Unsplit [8, 24) memcpy slice on { [4 x i32], ptr addrspace(1) } must emit
; packed sub-struct <{ [2 x i32], ptr addrspace(1) }> via getInnerTys ArrayType
; recursion (preserving the GC pointer instead of falling back to [16 x i8]).
; CHECK-LABEL: @mixed_array_ref_packed_substruct(
; CHECK-NOT: alloca %MixedArrayAndRef
; CHECK: alloca <{ [2 x i32], ptr addrspace(1) }>, align 8
; CHECK: ret void
define void @mixed_array_ref_packed_substruct(ptr %src, ptr %dst) gc "cangjie" {
entry:
  %a = alloca %MixedArrayAndRef, align 8
  %p0 = getelementptr inbounds %MixedArrayAndRef, ptr %a, i64 0, i32 0, i64 0
  store i64 0, ptr %p0, align 8
  %p8 = getelementptr inbounds %MixedArrayAndRef, ptr %a, i64 0, i32 0, i64 2
  call void @llvm.memcpy.p0.p0.i64(ptr align 8 %p8, ptr align 8 %src, i64 16, i1 false)
  call void @llvm.memcpy.p0.p0.i64(ptr align 8 %dst, ptr align 8 %p8, i64 16, i1 false)
  ret void
}

; Unsplit [8, 24) cross-element memcpy slice on [2 x { i64, ptr addrspace(1) }]
; must emit packed sub-struct <{ ptr addrspace(1), i64 }> via extractGCPtrOffsets
; and constructPackedSubStruct ArrayType recursion.
; CHECK-LABEL: @cross_array_elem_packed_substruct(
; CHECK-NOT: alloca [2 x %Elem]
; CHECK: alloca <{ ptr addrspace(1), i64 }>, align 8
; CHECK: ret void
define void @cross_array_elem_packed_substruct(ptr %src, ptr %dst) gc "cangjie" {
entry:
  %a = alloca [2 x %Elem], align 8
  %p0 = getelementptr inbounds [2 x %Elem], ptr %a, i64 0, i64 0, i32 0
  store i64 0, ptr %p0, align 8
  %p8 = getelementptr inbounds [2 x %Elem], ptr %a, i64 0, i64 0, i32 1
  call void @llvm.memcpy.p0.p0.i64(ptr align 8 %p8, ptr align 8 %src, i64 16, i1 false)
  call void @llvm.memcpy.p0.p0.i64(ptr align 8 %dst, ptr align 8 %p8, i64 16, i1 false)
  ret void
}

; CHECK-LABEL: @huge_ref_array_bails_out(
; CHECK: alloca %HugeRefArr
; CHECK: ret ptr addrspace(1)
define ptr addrspace(1) @huge_ref_array_bails_out(ptr addrspace(1) %x) gc "cangjie" {
entry:
  %a = alloca %HugeRefArr, align 8
  %p = getelementptr inbounds %HugeRefArr, ptr %a, i64 0, i32 0, i64 100
  store ptr addrspace(1) %x, ptr %p, align 8
  %v = load ptr addrspace(1), ptr %p, align 8
  ret ptr addrspace(1) %v
}

; CHECK-LABEL: @huge_prim_array_still_scalarizes(
; CHECK-NOT: alloca
; CHECK: ret i64 %x
define i64 @huge_prim_array_still_scalarizes(i64 %x) gc "cangjie" {
entry:
  %a = alloca %HugePrimArr, align 8
  %p = getelementptr inbounds %HugePrimArr, ptr %a, i64 0, i32 0, i64 100
  store i64 %x, ptr %p, align 8
  %v = load i64, ptr %p, align 8
  ret i64 %v
}

; Zero-length GC-pointer array [0 x ptr addrspace(1)] must not divide by zero
; in exceedsMaxCJGCPtrOffsets and must scalarize cleanly.
; CHECK-LABEL: @zero_len_ref_array_struct(
; CHECK-NOT: alloca
; CHECK: ret i64 %x
define i64 @zero_len_ref_array_struct(i64 %x) gc "cangjie" {
entry:
  %a = alloca %ZeroLenRefArr, align 8
  %p = getelementptr inbounds %ZeroLenRefArr, ptr %a, i64 0, i32 1
  store i64 %x, ptr %p, align 8
  %v = load i64, ptr %p, align 8
  ret i64 %v
}
