; RUN: opt -disable-verify -passes=cj-pea -S < %s | FileCheck %s
;
; Dead and partially initialized paths can leave undef or poison in a GC
; reference store. PEA must conservatively keep the allocation on the heap.

target datalayout = "e-m:e-p:64:64-p1:64:64-i64:64-n8:16:32:64-S128-ni:1:10:20"

%TypeInfo = type { i8*, i8, i8, i16, i32, i8*, i32, i8, i8, i16, i32*, i8*, i8*, i8*, %TypeInfo*, i8*, i8*, i8* }
%Payload = type { i8 addrspace(1)* }
@obj.ti = global %TypeInfo { i8* null, i8 -128, i8 0, i16 1, i32 16, i8* null, i32 0, i8 8, i8 1, i16 0, i32* null, i8* null, i8* null, i8* null, %TypeInfo* null, i8* null, i8* null, i8* null }, !RelatedType !0

declare i8 addrspace(1)* @CJ_MCC_NewObject(i8*, i32)
declare void @llvm.cj.gcwrite.ref(i8 addrspace(1)*, i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)*)
declare void @llvm.cj.gcwrite.static.ref(i8 addrspace(1)*, i8 addrspace(1)**)

@static_slot = global i8 addrspace(1)* null

; CHECK-LABEL: define void @null_gcwrite_static(
; CHECK: @llvm.cj.gcwrite.static.ref(i8 addrspace(1)* null
define void @null_gcwrite_static() gc "cangjie" {
entry:
  call void @llvm.cj.gcwrite.static.ref(i8 addrspace(1)* null, i8 addrspace(1)** @static_slot)
  ret void
}

; CHECK-LABEL: define void @invalid_store(
; CHECK: call i8 addrspace(1)* @CJ_MCC_NewObject
; CHECK: store i8 addrspace(1)* undef
define void @invalid_store() gc "cangjie" {
entry:
  %obj = call i8 addrspace(1)* @CJ_MCC_NewObject(i8* bitcast (%TypeInfo* @obj.ti to i8*), i32 16)
  %slot = getelementptr i8, i8 addrspace(1)* %obj, i64 8
  %slot.cast = bitcast i8 addrspace(1)* %slot to i8 addrspace(1)* addrspace(1)*
  store i8 addrspace(1)* undef, i8 addrspace(1)* addrspace(1)* %slot.cast
  ret void
}

; CHECK-LABEL: define void @invalid_gcwrite(
; CHECK: call i8 addrspace(1)* @CJ_MCC_NewObject
; CHECK: @llvm.cj.gcwrite.ref(i8 addrspace(1)* poison
define void @invalid_gcwrite() gc "cangjie" {
entry:
  %obj = call i8 addrspace(1)* @CJ_MCC_NewObject(i8* bitcast (%TypeInfo* @obj.ti to i8*), i32 16)
  %slot = getelementptr i8, i8 addrspace(1)* %obj, i64 8
  %slot.cast = bitcast i8 addrspace(1)* %slot to i8 addrspace(1)* addrspace(1)*
  call void @llvm.cj.gcwrite.ref(i8 addrspace(1)* poison, i8 addrspace(1)* %obj, i8 addrspace(1)* addrspace(1)* %slot.cast)
  ret void
}

!0 = !{%Payload undef}
