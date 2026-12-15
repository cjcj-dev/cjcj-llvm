; RUN: opt -opaque-pointers -passes=cj-exception-tail-outline -verify-each -S %s | FileCheck %s

%Record = type { [32 x i8] }

declare ptr addrspace(1) @"rt$CreateError_msg"(ptr) "cj.exception.factory"
declare void @CJ_MCC_ThrowException(ptr addrspace(1))

; CHECK-LABEL: define void @from_managed(
; CHECK:      call ptr addrspace(1) @"rt$CreateError_msg"(ptr %selected)
; CHECK-NEXT: call void @CJ_MCC_ThrowException
define void @from_managed(ptr addrspace(1) %base, ptr %native, i1 %cond) gc "cangjie" {
  %cast = addrspacecast ptr addrspace(1) %base to ptr
  %p1 = getelementptr i8, ptr %cast, i64 1
  %p2 = getelementptr i8, ptr %p1, i64 1
  %p3 = getelementptr i8, ptr %p2, i64 1
  %p4 = getelementptr i8, ptr %p3, i64 1
  %p5 = getelementptr i8, ptr %p4, i64 1
  %p6 = getelementptr i8, ptr %p5, i64 1
  %p7 = getelementptr i8, ptr %p6, i64 1
  %selected = select i1 %cond, ptr %native, ptr %p7
  %obj = call ptr addrspace(1) @"rt$CreateError_msg"(ptr %selected)
  call void @CJ_MCC_ThrowException(ptr addrspace(1) %obj)
  unreachable
}

; CHECK-LABEL: define void @from_sret(
; CHECK:      call ptr addrspace(1) @"rt$CreateError_msg"(ptr %p7)
; CHECK-NEXT: call void @CJ_MCC_ThrowException
define void @from_sret(ptr sret(%Record) %out) gc "cangjie" {
  %p1 = getelementptr i8, ptr %out, i64 1
  %p2 = getelementptr i8, ptr %p1, i64 1
  %p3 = getelementptr i8, ptr %p2, i64 1
  %p4 = getelementptr i8, ptr %p3, i64 1
  %p5 = getelementptr i8, ptr %p4, i64 1
  %p6 = getelementptr i8, ptr %p5, i64 1
  %p7 = getelementptr i8, ptr %p6, i64 1
  %obj = call ptr addrspace(1) @"rt$CreateError_msg"(ptr %p7)
  call void @CJ_MCC_ThrowException(ptr addrspace(1) %obj)
  unreachable
}

; An unreachable self-edge can supply a PHI with no underlying root.
; CHECK-LABEL: define void @rootless_phi(
; CHECK:      call ptr addrspace(1) @"rt$CreateError_msg"(ptr %p)
; CHECK-NEXT: call void @CJ_MCC_ThrowException
define void @rootless_phi(i1 %cond) gc "cangjie" {
entry:
  ret void

dead:
  %p = phi ptr [ %p, %dead ]
  br i1 %cond, label %dead, label %throw

throw:
  %obj = call ptr addrspace(1) @"rt$CreateError_msg"(ptr %p)
  call void @CJ_MCC_ThrowException(ptr addrspace(1) %obj)
  unreachable
}

; CHECK-LABEL: define void @explicit_optnone(
; CHECK:      call ptr addrspace(1) @"rt$CreateError_msg"(ptr %p)
; CHECK-NEXT: call void @CJ_MCC_ThrowException
define void @explicit_optnone(ptr %p) noinline optnone gc "cangjie" {
  %obj = call ptr addrspace(1) @"rt$CreateError_msg"(ptr %p)
  call void @CJ_MCC_ThrowException(ptr addrspace(1) %obj)
  unreachable
}

; A long chain rooted in an ordinary native argument remains transferable.
; CHECK-LABEL: define void @from_native(
; CHECK:      call void @"__cj$exception_tail_helper_factory"(ptr %p7,
; CHECK-NEXT: unreachable
define void @from_native(ptr %base) gc "cangjie" {
  %p1 = getelementptr i8, ptr %base, i64 1
  %p2 = getelementptr i8, ptr %p1, i64 1
  %p3 = getelementptr i8, ptr %p2, i64 1
  %p4 = getelementptr i8, ptr %p3, i64 1
  %p5 = getelementptr i8, ptr %p4, i64 1
  %p6 = getelementptr i8, ptr %p5, i64 1
  %p7 = getelementptr i8, ptr %p6, i64 1
  %obj = call ptr addrspace(1) @"rt$CreateError_msg"(ptr %p7)
  call void @CJ_MCC_ThrowException(ptr addrspace(1) %obj)
  unreachable
}
