; RUN: opt -passes=cj-exception-tail-outline -verify-each -S < %s | FileCheck %s
; RUN: opt -passes='cj-exception-tail-outline,cj-exception-tail-outline' -verify-each -S < %s | FileCheck %s
;
; `(ref)` and `(ref, String*)` constructors (Exception(), IndexOutOfBounds(msg),
; ...) outline into one shared helper per constructor type, also when the
; optimizer inferred non-ABI attributes (noundef, nonnull, ...) on the calls.
; Attributes that change value passing (byval, sret, inreg) still bail out.
%TypeInfo = type { i8*, i8, i8, i16, i32, i8*, i32, i8, i8, i32*, i8*, i8*, i8*, i8*, i8*, i8* }
%"record.std.core:String" = type { i8 addrspace(1)*, i32, i32 }
@exc_a = external global %TypeInfo
@exc_b = external global %TypeInfo

declare noalias i8 addrspace(1)* @CJ_MCC_NewObject(i8*, i32)
declare void @CJ_MCC_ThrowException(i8 addrspace(1)*)
declare void @ctor0_a(i8 addrspace(1)*)
declare void @ctor0_b(i8 addrspace(1)*)
declare void @ctor_msg_a(i8 addrspace(1)*, %"record.std.core:String"*)
declare void @ctor_msg_b(i8 addrspace(1)*, %"record.std.core:String"*)
declare void @ctor_byval(i8 addrspace(1)*, %"record.std.core:String"* byval(%"record.std.core:String"))
declare void @ctor_inreg(i8 addrspace(1)*, %"record.std.core:String"*)

; CHECK-LABEL: define void @noarg_a(
; CHECK-NEXT: call void @"__cj$exception_tail_helper_args0_alloc_noalias"(i8* bitcast (%TypeInfo* @exc_a to i8*), i32 40, void (i8 addrspace(1)*)* @ctor0_a)
; CHECK-NEXT: unreachable
define void @noarg_a() gc "cangjie" {
  %obj = call noalias noundef nonnull i8 addrspace(1)* @CJ_MCC_NewObject(i8* nonnull bitcast (%TypeInfo* @exc_a to i8*), i32 40)
  call void @ctor0_a(i8 addrspace(1)* noundef nonnull %obj)
  call void @CJ_MCC_ThrowException(i8 addrspace(1)* noundef nonnull %obj)
  unreachable
}

; CHECK-LABEL: define void @noarg_b(
; CHECK-NEXT: call void @"__cj$exception_tail_helper_args0_alloc_noalias"(i8* bitcast (%TypeInfo* @exc_b to i8*), i32 48, void (i8 addrspace(1)*)* @ctor0_b)
; CHECK-NEXT: unreachable
define void @noarg_b() gc "cangjie" {
  %obj = call noalias i8 addrspace(1)* @CJ_MCC_NewObject(i8* bitcast (%TypeInfo* @exc_b to i8*), i32 48)
  call void @ctor0_b(i8 addrspace(1)* %obj)
  call void @CJ_MCC_ThrowException(i8 addrspace(1)* %obj)
  unreachable
}

; CHECK-LABEL: define void @msg_a(
; CHECK-NEXT: %msg = alloca %"record.std.core:String"
; CHECK-NEXT: call void @"__cj$exception_tail_helper_args1_alloc_noalias"(i8* bitcast (%TypeInfo* @exc_a to i8*), i32 40, void (i8 addrspace(1)*, %"record.std.core:String"*)* @ctor_msg_a, %"record.std.core:String"* %msg)
; CHECK-NEXT: unreachable
define void @msg_a() gc "cangjie" {
  %msg = alloca %"record.std.core:String"
  %obj = call noalias noundef i8 addrspace(1)* @CJ_MCC_NewObject(i8* bitcast (%TypeInfo* @exc_a to i8*), i32 40)
  call void @ctor_msg_a(i8 addrspace(1)* noundef %obj, %"record.std.core:String"* noundef nonnull readonly %msg)
  call void @CJ_MCC_ThrowException(i8 addrspace(1)* %obj)
  unreachable
}

; CHECK-LABEL: define void @msg_b(
; CHECK-NEXT: %msg = alloca %"record.std.core:String"
; CHECK-NEXT: call void @"__cj$exception_tail_helper_args1_alloc_noalias"(i8* bitcast (%TypeInfo* @exc_b to i8*), i32 48, void (i8 addrspace(1)*, %"record.std.core:String"*)* @ctor_msg_b, %"record.std.core:String"* %msg)
; CHECK-NEXT: unreachable
define void @msg_b() gc "cangjie" {
  %msg = alloca %"record.std.core:String"
  %obj = call noalias i8 addrspace(1)* @CJ_MCC_NewObject(i8* bitcast (%TypeInfo* @exc_b to i8*), i32 48)
  call void @ctor_msg_b(i8 addrspace(1)* %obj, %"record.std.core:String"* nonnull %msg)
  call void @CJ_MCC_ThrowException(i8 addrspace(1)* %obj)
  unreachable
}

; ABI-changing attributes keep the tail inline.
; CHECK-LABEL: define void @byval_msg(
; CHECK: call void @ctor_byval(
; CHECK-NEXT: call void @CJ_MCC_ThrowException(
define void @byval_msg() gc "cangjie" {
  %msg = alloca %"record.std.core:String"
  %obj = call noalias i8 addrspace(1)* @CJ_MCC_NewObject(i8* bitcast (%TypeInfo* @exc_a to i8*), i32 40)
  call void @ctor_byval(i8 addrspace(1)* %obj, %"record.std.core:String"* byval(%"record.std.core:String") %msg)
  call void @CJ_MCC_ThrowException(i8 addrspace(1)* %obj)
  unreachable
}

; CHECK-LABEL: define void @inreg_msg(
; CHECK: call void @ctor_inreg(
; CHECK-NEXT: call void @CJ_MCC_ThrowException(
define void @inreg_msg() gc "cangjie" {
  %msg = alloca %"record.std.core:String"
  %obj = call noalias i8 addrspace(1)* @CJ_MCC_NewObject(i8* bitcast (%TypeInfo* @exc_a to i8*), i32 40)
  call void @ctor_inreg(i8 addrspace(1)* %obj, %"record.std.core:String"* inreg %msg)
  call void @CJ_MCC_ThrowException(i8 addrspace(1)* %obj)
  unreachable
}

; CHECK-LABEL: define void @sret_alloc(
; CHECK: call noalias i8 addrspace(1)* @CJ_MCC_NewObject(i8* sret(i8)
; CHECK-NEXT: call void @ctor0_a(
; CHECK-NEXT: call void @CJ_MCC_ThrowException(
define void @sret_alloc() gc "cangjie" {
  %obj = call noalias i8 addrspace(1)* @CJ_MCC_NewObject(i8* sret(i8) bitcast (%TypeInfo* @exc_a to i8*), i32 40)
  call void @ctor0_a(i8 addrspace(1)* %obj)
  call void @CJ_MCC_ThrowException(i8 addrspace(1)* %obj)
  unreachable
}

; Exactly one helper per constructor type, shared by both exception classes.
; CHECK: define internal void @"__cj$exception_tail_helper_args0_alloc_noalias"(i8* %alloc_ti, i32 %alloc_size, void (i8 addrspace(1)*)* %ctor) [[ATTRS:#[0-9]+]] gc "cangjie"
; CHECK-NEXT: entry:
; CHECK-NEXT: %obj = call noalias i8 addrspace(1)* @CJ_MCC_NewObject(i8* %alloc_ti, i32 %alloc_size)
; CHECK-NEXT: call void %ctor(i8 addrspace(1)* %obj)
; CHECK-NEXT: call void @CJ_MCC_ThrowException(i8 addrspace(1)* %obj)
; CHECK-NEXT: unreachable
; CHECK: define internal void @"__cj$exception_tail_helper_args1_alloc_noalias"(i8* %alloc_ti, i32 %alloc_size, void (i8 addrspace(1)*, %"record.std.core:String"*)* %ctor, %"record.std.core:String"* %0) [[ATTRS]] gc "cangjie"
; CHECK-NEXT: entry:
; CHECK-NEXT: %obj = call noalias i8 addrspace(1)* @CJ_MCC_NewObject(i8* %alloc_ti, i32 %alloc_size)
; CHECK-NEXT: call void %ctor(i8 addrspace(1)* %obj, %"record.std.core:String"* %0)
; CHECK-NEXT: call void @CJ_MCC_ThrowException(i8 addrspace(1)* %obj)
; CHECK-NEXT: unreachable
; CHECK-NOT: define {{.*}}@"__cj$exception_tail_helper
; CHECK: attributes [[ATTRS]] = { cold minsize noinline noreturn optsize }
