; RUN: opt --cangjie-pipeline -passes=cj-object-reuse-opt -verify-each -S %s | FileCheck %s

; Reusing an object rewrites its whole allocation, so the escape check must
; cover every pointer derived from the allocation, not only the constructor
; receiver. Here the receiver is a cast of the allocation and the escaping
; use goes through the allocation itself or a sibling cast of it.

%TypeInfo = type { i8*, i8, i8, i16, i32 }
%Obj = type { i64 }
@info = global %TypeInfo { i8* null, i8 22, i8 65, i16 3, i32 8 } #0
@g = global i8 addrspace(1)* null

declare void @"obj<init>"(%Obj addrspace(1)* nocapture, %TypeInfo*)
declare void @capture(i64 addrspace(1)*)
declare i8 addrspace(1)* @llvm.cj.malloc.object(i8*, i32)

; Neither allocation escapes: the second object reuses the first.
; CHECK-LABEL: define void @no_escape(
; CHECK: call void @"obj<init>"(%Obj addrspace(1)* %ra,
; CHECK: call void @"obj<init>"(%Obj addrspace(1)* %ra,
define void @no_escape() {
  %a = call noalias i8 addrspace(1)* @llvm.cj.malloc.object(i8* bitcast (%TypeInfo* @info to i8*), i32 8)
  %ra = bitcast i8 addrspace(1)* %a to %Obj addrspace(1)*
  call void @"obj<init>"(%Obj addrspace(1)* %ra, %TypeInfo* @info)
  %b = call noalias i8 addrspace(1)* @llvm.cj.malloc.object(i8* bitcast (%TypeInfo* @info to i8*), i32 8)
  %rb = bitcast i8 addrspace(1)* %b to %Obj addrspace(1)*
  call void @"obj<init>"(%Obj addrspace(1)* %rb, %TypeInfo* @info)
  ret void
}

; The first allocation is published through @g before construction.
; CHECK-LABEL: define void @allocation_stored(
; CHECK: call void @"obj<init>"(%Obj addrspace(1)* %ra,
; CHECK: call void @"obj<init>"(%Obj addrspace(1)* %rb,
define void @allocation_stored() {
  %a = call noalias i8 addrspace(1)* @llvm.cj.malloc.object(i8* bitcast (%TypeInfo* @info to i8*), i32 8)
  store i8 addrspace(1)* %a, i8 addrspace(1)** @g
  %ra = bitcast i8 addrspace(1)* %a to %Obj addrspace(1)*
  call void @"obj<init>"(%Obj addrspace(1)* %ra, %TypeInfo* @info)
  %b = call noalias i8 addrspace(1)* @llvm.cj.malloc.object(i8* bitcast (%TypeInfo* @info to i8*), i32 8)
  %rb = bitcast i8 addrspace(1)* %b to %Obj addrspace(1)*
  call void @"obj<init>"(%Obj addrspace(1)* %rb, %TypeInfo* @info)
  ret void
}

; The second allocation escapes; redirecting its constructor would leave the
; published object uninitialized.
; CHECK-LABEL: define void @recipient_stored(
; CHECK: call void @"obj<init>"(%Obj addrspace(1)* %ra,
; CHECK: call void @"obj<init>"(%Obj addrspace(1)* %rb,
define void @recipient_stored() {
  %a = call noalias i8 addrspace(1)* @llvm.cj.malloc.object(i8* bitcast (%TypeInfo* @info to i8*), i32 8)
  %ra = bitcast i8 addrspace(1)* %a to %Obj addrspace(1)*
  call void @"obj<init>"(%Obj addrspace(1)* %ra, %TypeInfo* @info)
  %b = call noalias i8 addrspace(1)* @llvm.cj.malloc.object(i8* bitcast (%TypeInfo* @info to i8*), i32 8)
  store i8 addrspace(1)* %b, i8 addrspace(1)** @g
  %rb = bitcast i8 addrspace(1)* %b to %Obj addrspace(1)*
  call void @"obj<init>"(%Obj addrspace(1)* %rb, %TypeInfo* @info)
  ret void
}

; A sibling cast of the first allocation is passed to a capturing call.
; CHECK-LABEL: define void @sibling_cast_captured(
; CHECK: call void @"obj<init>"(%Obj addrspace(1)* %ra,
; CHECK: call void @"obj<init>"(%Obj addrspace(1)* %rb,
define void @sibling_cast_captured() {
  %a = call noalias i8 addrspace(1)* @llvm.cj.malloc.object(i8* bitcast (%TypeInfo* @info to i8*), i32 8)
  %ra = bitcast i8 addrspace(1)* %a to %Obj addrspace(1)*
  call void @"obj<init>"(%Obj addrspace(1)* %ra, %TypeInfo* @info)
  %sa = bitcast i8 addrspace(1)* %a to i64 addrspace(1)*
  call void @capture(i64 addrspace(1)* %sa)
  %b = call noalias i8 addrspace(1)* @llvm.cj.malloc.object(i8* bitcast (%TypeInfo* @info to i8*), i32 8)
  %rb = bitcast i8 addrspace(1)* %b to %Obj addrspace(1)*
  call void @"obj<init>"(%Obj addrspace(1)* %rb, %TypeInfo* @info)
  ret void
}

; The first allocation is returned to the caller.
; CHECK-LABEL: define i8 addrspace(1)* @allocation_returned(
; CHECK: call void @"obj<init>"(%Obj addrspace(1)* %ra,
; CHECK: call void @"obj<init>"(%Obj addrspace(1)* %rb,
; CHECK: ret i8 addrspace(1)* %a
define i8 addrspace(1)* @allocation_returned() {
  %a = call noalias i8 addrspace(1)* @llvm.cj.malloc.object(i8* bitcast (%TypeInfo* @info to i8*), i32 8)
  %ra = bitcast i8 addrspace(1)* %a to %Obj addrspace(1)*
  call void @"obj<init>"(%Obj addrspace(1)* %ra, %TypeInfo* @info)
  %b = call noalias i8 addrspace(1)* @llvm.cj.malloc.object(i8* bitcast (%TypeInfo* @info to i8*), i32 8)
  %rb = bitcast i8 addrspace(1)* %b to %Obj addrspace(1)*
  call void @"obj<init>"(%Obj addrspace(1)* %rb, %TypeInfo* @info)
  ret i8 addrspace(1)* %a
}

attributes #0 = { "NotModifiableClass" }
