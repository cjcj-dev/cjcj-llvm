; RUN: opt -passes='cj-exception-tail-outline,cj-ir-verifier' -verify-each -S %s | FileCheck %s

%Object = type { i64 }
%Record = type { i64 }

declare void @CJ_MCC_ThrowException(i8 addrspace(1)*)
declare i8 addrspace(1)* @"rt$CreateManagedError_msg"(%Object addrspace(1)*) "cj.exception.factory"
declare i8 addrspace(1)* @"rt$CreateOtherError_msg"(i8 addrspace(1)*) "cj.exception.factory"
declare i8 addrspace(1)* @"rt$CreateRecordError_msg"(%Record*) "cj.exception.factory"
declare i8 addrspace(1)* @llvm.ptrmask.p1i8.i64(i8 addrspace(1)*, i64)

; CHECK-LABEL: define void @forward_base(
; CHECK: call void @"__cj$exception_tail_helper_factory"(i8 addrspace(1)* %base,
define void @forward_base(i8 addrspace(1)* %base) gc "cangjie" {
  %typed = bitcast i8 addrspace(1)* %base to %Object addrspace(1)*
  %obj = call i8 addrspace(1)* @"rt$CreateManagedError_msg"(%Object addrspace(1)* %typed)
  call void @CJ_MCC_ThrowException(i8 addrspace(1)* %obj)
  unreachable
}

; A cast does not make record_mut's derived receiver into a base reference.
; CHECK-LABEL: define void @keep_mut_receiver(
; CHECK: call i8 addrspace(1)* @"rt$CreateOtherError_msg"
; CHECK-NEXT: call void @CJ_MCC_ThrowException
define void @keep_mut_receiver(%Record* sret(%Record) %out, %Object addrspace(1)* %this, i8 addrspace(1)* %base) "record_mut" gc "cangjie" {
  %bytes = bitcast %Object addrspace(1)* %this to i8 addrspace(1)*
  %obj = call i8 addrspace(1)* @"rt$CreateOtherError_msg"(i8 addrspace(1)* %bytes)
  call void @CJ_MCC_ThrowException(i8 addrspace(1)* %obj)
  unreachable
}

; A pointer intrinsic can also return a derived value.
; CHECK-LABEL: define void @keep_masked_interior(
; CHECK: call i8 addrspace(1)* @"rt$CreateOtherError_msg"
; CHECK-NEXT: call void @CJ_MCC_ThrowException
define void @keep_masked_interior(i8 addrspace(1)* %base) gc "cangjie" {
  %field = getelementptr i8, i8 addrspace(1)* %base, i64 16
  %masked = call i8 addrspace(1)* @llvm.ptrmask.p1i8.i64(i8 addrspace(1)* %field, i64 -8)
  %obj = call i8 addrspace(1)* @"rt$CreateOtherError_msg"(i8 addrspace(1)* %masked)
  call void @CJ_MCC_ThrowException(i8 addrspace(1)* %obj)
  unreachable
}

; CHECK-LABEL: define void @keep_sret(
; CHECK: call i8 addrspace(1)* @"rt$CreateRecordError_msg"
; CHECK-NEXT: call void @CJ_MCC_ThrowException
define void @keep_sret(%Record* sret(%Record) %out) gc "cangjie" {
  %obj = call i8 addrspace(1)* @"rt$CreateRecordError_msg"(%Record* %out)
  call void @CJ_MCC_ThrowException(i8 addrspace(1)* %obj)
  unreachable
}

; CHECK-LABEL: define void @keep_byval(
; CHECK: call i8 addrspace(1)* @"rt$CreateRecordError_msg"
; CHECK-NEXT: call void @CJ_MCC_ThrowException
define void @keep_byval(%Record* byval(%Record) %in) gc "cangjie" {
  %obj = call i8 addrspace(1)* @"rt$CreateRecordError_msg"(%Record* %in)
  call void @CJ_MCC_ThrowException(i8 addrspace(1)* %obj)
  unreachable
}

; CHECK-LABEL: define internal void @"__cj$exception_tail_helper_factory"(i8 addrspace(1)* %0,
; CHECK: %[[TYPED:.*]] = bitcast i8 addrspace(1)* %0 to %Object addrspace(1)*
; CHECK-NEXT: %obj = call i8 addrspace(1)* %factory(%Object addrspace(1)* %[[TYPED]])
