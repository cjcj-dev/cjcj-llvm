; RUN: opt --opaque-pointers -cangjie-pipeline -passes=sroa -S < %s | FileCheck %s
;
; Under the Cangjie pipeline SROA used to skip every stack struct holding an
; array. Structs whose arrays are sized and ref-free are now sliced/promoted;
; arrays that may carry GC refs (addrspace(1) elements, or the erased [N x i8]
; generic carrier) still keep the whole alloca.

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
; CHECK: alloca %RefArr
; CHECK: ret ptr addrspace(1)
define ptr addrspace(1) @ref_array(ptr addrspace(1) %x) {
entry:
  %a = alloca %RefArr, align 8
  %p = getelementptr inbounds %RefArr, ptr %a, i64 0, i32 1, i64 1
  store ptr addrspace(1) %x, ptr %p, align 8
  %v = load ptr addrspace(1), ptr %p, align 8
  ret ptr addrspace(1) %v
}

; CHECK-LABEL: @i8_carrier(
; CHECK: alloca %Carrier
; CHECK: ret i64
define i64 @i8_carrier(i64 %x) {
entry:
  %a = alloca %Carrier, align 8
  %p = getelementptr inbounds %Carrier, ptr %a, i64 0, i32 1, i64 8
  store i64 %x, ptr %p, align 8
  %v = load i64, ptr %p, align 8
  ret i64 %v
}
