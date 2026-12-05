; RUN: opt --cangjie-pipeline -passes=cj-object-reuse-opt -verify-each -S %s | FileCheck %s

%TypeInfo = type { i8*, i8, i8, i16, i32 }
@info = global %TypeInfo { i8* null, i8 22, i8 65, i16 3, i32 8 } #0

declare void @"receiverless<init>"(i8* nocapture, %TypeInfo*)
declare void @"class<init>"(i8 addrspace(1)* nocapture, %TypeInfo*)
declare i8 addrspace(1)* @llvm.cj.malloc.object(i8*, i32)

; After receiver elimination an unrelated, smaller native pointer can become
; the first argument while the original TypeInfo remains in the last slot.
; CHECK-LABEL: define void @receiverless(
; CHECK: call void @"receiverless<init>"(i8* %small,
; CHECK: call void @"receiverless<init>"(i8* %full,
define void @receiverless() {
  %small = alloca i8
  call void @"receiverless<init>"(i8* %small, %TypeInfo* @info)
  %full = alloca i8, i32 8
  call void @"receiverless<init>"(i8* %full, %TypeInfo* @info)
  ret void
}

; A receiver in the managed address space still requires the complete size.
; CHECK-LABEL: define void @stack_size_mismatch(
; CHECK: call void @"class<init>"(i8 addrspace(1)* %small,
; CHECK: call void @"class<init>"(i8 addrspace(1)* %full,
define void @stack_size_mismatch() {
  %a = alloca i8
  %small = addrspacecast i8* %a to i8 addrspace(1)*
  call void @"class<init>"(i8 addrspace(1)* %small, %TypeInfo* @info)
  %b = alloca i8, i32 8
  %full = addrspacecast i8* %b to i8 addrspace(1)*
  call void @"class<init>"(i8 addrspace(1)* %full, %TypeInfo* @info)
  ret void
}

; CHECK-LABEL: define void @heap_size_mismatch(
; CHECK: call void @"class<init>"(i8 addrspace(1)* %small,
; CHECK: call void @"class<init>"(i8 addrspace(1)* %full,
define void @heap_size_mismatch() {
  %small = call noalias i8 addrspace(1)* @llvm.cj.malloc.object(i8* bitcast (%TypeInfo* @info to i8*), i32 1)
  call void @"class<init>"(i8 addrspace(1)* %small, %TypeInfo* @info)
  %full = call noalias i8 addrspace(1)* @llvm.cj.malloc.object(i8* bitcast (%TypeInfo* @info to i8*), i32 8)
  call void @"class<init>"(i8 addrspace(1)* %full, %TypeInfo* @info)
  ret void
}

; CHECK-LABEL: define void @heap_size_matches(
; CHECK: call void @"class<init>"(i8 addrspace(1)* %a,
; CHECK: call void @"class<init>"(i8 addrspace(1)* %a,
define void @heap_size_matches() {
  %a = call noalias i8 addrspace(1)* @llvm.cj.malloc.object(i8* bitcast (%TypeInfo* @info to i8*), i32 8)
  call void @"class<init>"(i8 addrspace(1)* %a, %TypeInfo* @info)
  %b = call noalias i8 addrspace(1)* @llvm.cj.malloc.object(i8* bitcast (%TypeInfo* @info to i8*), i32 8)
  call void @"class<init>"(i8 addrspace(1)* %b, %TypeInfo* @info)
  ret void
}

%MalformedTypeInfo = type { i8*, i8, i8, i16, <2 x i32> }
@bad_size = global %MalformedTypeInfo { i8* null, i8 22, i8 65, i16 3, <2 x i32> <i32 8, i32 8> } #0

declare void @"bad-size<init>"(i8 addrspace(1)* nocapture, %MalformedTypeInfo*)

; CHECK-LABEL: define void @noninteger_typeinfo_size(
; CHECK: call void @"bad-size<init>"(i8 addrspace(1)* %first,
; CHECK: call void @"bad-size<init>"(i8 addrspace(1)* %second,
define void @noninteger_typeinfo_size() {
  %a = alloca i8, i32 8
  %first = addrspacecast i8* %a to i8 addrspace(1)*
  call void @"bad-size<init>"(i8 addrspace(1)* %first, %MalformedTypeInfo* @bad_size)
  %b = alloca i8, i32 8
  %second = addrspacecast i8* %b to i8 addrspace(1)*
  call void @"bad-size<init>"(i8 addrspace(1)* %second, %MalformedTypeInfo* @bad_size)
  ret void
}

attributes #0 = { "NotModifiableClass" }
