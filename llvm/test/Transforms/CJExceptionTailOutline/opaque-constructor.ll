; RUN: opt -opaque-pointers -passes=cj-exception-tail-outline -verify-each -S %s | FileCheck %s

declare ptr addrspace(1) @CJ_MCC_NewObject(ptr, i32)
declare void @CJ_MCC_ThrowException(ptr addrspace(1))
declare ptr addrspace(1) @ctor(ptr addrspace(1), ptr, ptr)

; The constructor and allocator use independent operands even when the pointer
; types no longer encode a pointee.
; CHECK-LABEL: define void @raise(
; CHECK-NEXT: call void @"__cj$exception_tail_helper_string_ref"(ptr %alloc, i32 32, ptr @ctor, ptr %ti, ptr %msg)
; CHECK-NEXT: unreachable
define void @raise(ptr %alloc, ptr %msg, ptr %ti) gc "cangjie" {
  %obj = call ptr addrspace(1) @CJ_MCC_NewObject(ptr %alloc, i32 32)
  %updated = call ptr addrspace(1) @ctor(ptr addrspace(1) %obj, ptr %msg, ptr %ti)
  call void @CJ_MCC_ThrowException(ptr addrspace(1) %updated)
  unreachable
}

; CHECK-LABEL: define internal void @"__cj$exception_tail_helper_string_ref"(
; CHECK: %obj = call ptr addrspace(1) @CJ_MCC_NewObject(ptr %alloc_ti, i32 %alloc_size)
; CHECK-NEXT: %[[INITIALIZED:.*]] = call ptr addrspace(1) %ctor(ptr addrspace(1) %obj, ptr %msg, ptr %ctor_ti)
; CHECK-NEXT: call void @CJ_MCC_ThrowException(ptr addrspace(1) %[[INITIALIZED]])
