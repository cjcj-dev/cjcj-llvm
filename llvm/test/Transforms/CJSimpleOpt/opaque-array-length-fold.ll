; RUN: opt -opaque-pointers -passes=cj-simple-opt -verify-each -S %s | FileCheck %s

; AS1 uses 64-bit pointers and 32-bit GEP indices.
target datalayout = "e-p:64:64-p1:64:64:64:32-i64:64"

%Chunk = type { ptr addrspace(1), i64, i64 }
%ArrayLayout.payload = type { { i64 }, [0 x %Chunk] }
%ArrayLayout.full = type { { ptr, i64 }, [0 x %Chunk] }

declare ptr addrspace(1) @CJ_MCC_NewArray(ptr, i64, i64)

define i64 @dynamic_element(ptr %ti, i64 %i) {
; CHECK-LABEL: @dynamic_element(
; CHECK: ret i64 %start
  %array = call ptr addrspace(1) @CJ_MCC_NewArray(ptr %ti, i64 1024, i64 0)
  %payload = getelementptr ptr, ptr addrspace(1) %array, i64 1
  %elem = getelementptr inbounds %ArrayLayout.payload, ptr addrspace(1) %payload, i64 0, i32 1, i64 %i
  %field = getelementptr inbounds i8, ptr addrspace(1) %elem, i64 8
  %start = load i64, ptr addrspace(1) %field
  ret i64 %start
}

define i64 @first_element(ptr %ti) {
; CHECK-LABEL: @first_element(
; CHECK: ret i64 %start
  %array = call ptr addrspace(1) @CJ_MCC_NewArray(ptr %ti, i64 1024, i64 0)
  %payload = getelementptr ptr, ptr addrspace(1) %array, i64 1
  %elem = getelementptr inbounds %ArrayLayout.payload, ptr addrspace(1) %payload, i64 0, i32 1, i64 0
  %field = getelementptr inbounds i8, ptr addrspace(1) %elem, i64 8
  %start = load i64, ptr addrspace(1) %field
  ret i64 %start
}

define i64 @scaled_index(ptr %ti) {
; CHECK-LABEL: @scaled_index(
; CHECK: ret i64 %value
  %array = call ptr addrspace(1) @CJ_MCC_NewArray(ptr %ti, i64 1024, i64 0)
  %field = getelementptr i64, ptr addrspace(1) %array, i64 8
  %value = load i64, ptr addrspace(1) %field
  ret i64 %value
}

define i64 @byte_offset(ptr %ti) {
; CHECK-LABEL: @byte_offset(
; CHECK: ret i64 1024
  %array = call ptr addrspace(1) @CJ_MCC_NewArray(ptr %ti, i64 1024, i64 0)
  %field = getelementptr i8, ptr addrspace(1) %array, i64 8
  %length = load i64, ptr addrspace(1) %field
  ret i64 %length
}

define i64 @pointer_stride(ptr %ti) {
; CHECK-LABEL: @pointer_stride(
; CHECK: ret i64 1024
  %array = call ptr addrspace(1) @CJ_MCC_NewArray(ptr %ti, i64 1024, i64 0)
  %field = getelementptr ptr, ptr addrspace(1) %array, i64 1
  %length = load i64, ptr addrspace(1) %field
  ret i64 %length
}

define i64 @full_layout(ptr %ti) {
; CHECK-LABEL: @full_layout(
; CHECK: ret i64 1024
  %array = call ptr addrspace(1) @CJ_MCC_NewArray(ptr %ti, i64 1024, i64 0)
  %field = getelementptr %ArrayLayout.full, ptr addrspace(1) %array, i64 0, i32 0, i32 1
  %length = load i64, ptr addrspace(1) %field
  ret i64 %length
}

define i64 @payload_layout(ptr %ti) {
; CHECK-LABEL: @payload_layout(
; CHECK: ret i64 1024
  %array = call ptr addrspace(1) @CJ_MCC_NewArray(ptr %ti, i64 1024, i64 0)
  %payload = getelementptr ptr, ptr addrspace(1) %array, i64 1
  %field = getelementptr %ArrayLayout.payload, ptr addrspace(1) %payload, i64 0, i32 0, i32 0
  %length = load i64, ptr addrspace(1) %field
  ret i64 %length
}

define i64 @volatile_length(ptr %ti) {
; CHECK-LABEL: @volatile_length(
; CHECK: ret i64 %length
  %array = call ptr addrspace(1) @CJ_MCC_NewArray(ptr %ti, i64 1024, i64 0)
  %field = getelementptr i8, ptr addrspace(1) %array, i64 8
  %length = load volatile i64, ptr addrspace(1) %field
  ret i64 %length
}

define i64 @atomic_length(ptr %ti) {
; CHECK-LABEL: @atomic_length(
; CHECK: ret i64 %length
  %array = call ptr addrspace(1) @CJ_MCC_NewArray(ptr %ti, i64 1024, i64 0)
  %field = getelementptr i8, ptr addrspace(1) %array, i64 8
  %length = load atomic i64, ptr addrspace(1) %field acquire, align 8
  ret i64 %length
}
