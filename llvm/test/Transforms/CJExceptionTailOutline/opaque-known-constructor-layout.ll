; RUN: opt --opaque-pointers -passes=cj-exception-tail-outline -verify-each -S %s | FileCheck %s

%TypeInfo = type { ptr, i8, i8, i16, i32, ptr, i32, i8, i8, i16, ptr, ptr, ptr, ptr, ptr, ptr, ptr, ptr }
%"record.std.core:String" = type { ptr addrspace(1), i32, i32 }
%Wrapper = type { %"record.std.core:String", i32 }
@ti = external global %TypeInfo

declare ptr addrspace(1) @CJ_MCC_NewObject(ptr, i32)
declare void @CJ_MCC_ThrowException(ptr addrspace(1))
declare ptr addrspace(1) @ctor(ptr addrspace(1), ptr, ptr)

; A first-field GEP carries the String type even at offset zero.
; CHECK-LABEL: define void @known_string(
; CHECK: call void @"__cj$exception_tail_helper_string_ref"
define void @known_string() gc "cangjie" {
  %slot = alloca %Wrapper
  %msg = getelementptr %Wrapper, ptr %slot, i32 0, i32 0
  %obj = call ptr addrspace(1) @CJ_MCC_NewObject(ptr @ti, i32 32)
  %res = call ptr addrspace(1) @ctor(ptr addrspace(1) %obj, ptr %msg, ptr @ti)
  call void @CJ_MCC_ThrowException(ptr addrspace(1) %res)
  unreachable
}
; CHECK-LABEL: define void @different_layout(
; CHECK: call ptr addrspace(1) @ctor
; CHECK-NEXT: call void @CJ_MCC_ThrowException
define void @different_layout() gc "cangjie" {
  %slot = alloca %Wrapper
  %obj = call ptr addrspace(1) @CJ_MCC_NewObject(ptr @ti, i32 32)
  %res = call ptr addrspace(1) @ctor(ptr addrspace(1) %obj, ptr %slot, ptr @ti)
  call void @CJ_MCC_ThrowException(ptr addrspace(1) %res)
  unreachable
}
