; RUN: opt -passes=asan -cj-asan=true -S < %s | FileCheck %s

target datalayout = "e-m:e-p270:32:32-p271:32:32-p272:64:64-i64:64-i128:128-f80:128-n8:16:32:64-S128"
target triple = "x86_64-unknown-linux-gnu"

declare void @abort() noreturn
declare void @escape(ptr)

; An unmanaged function with sanitize_address must keep standard ASan memory,
; stack, and noreturn instrumentation even when -cj-asan=true is enabled.
; CHECK-LABEL: define i32 @unmanaged_asan(ptr %p){{.*}} {
; CHECK:       call void @__asan_report_load4(
; CHECK:       call void @__asan_handle_no_return()
; CHECK-NOT:   CJ_MCC_AsanHandleNoReturn
define i32 @unmanaged_asan(ptr %p) sanitize_address {
  %buf = alloca [16 x i8], align 1
  call void @escape(ptr %buf)
  %v = load i32, ptr %p, align 4
  %cmp = icmp eq i32 %v, 0
  br i1 %cmp, label %trap, label %done
trap:
  call void @abort()
  unreachable
done:
  ret i32 %v
}

; disable_sanitizer_instrumentation must be honored even under -cj-asan=true.
; CHECK-LABEL: define void @disabled_asan(){{.*}} {
; CHECK-NEXT:  call void @abort()
; CHECK-NEXT:  unreachable
define void @disabled_asan() disable_sanitizer_instrumentation {
  call void @abort()
  unreachable
}

; A managed Cangjie function without address_sanitize_stack bypasses redundant
; load/store instrumentation and uses CJ_MCC_AsanHandleNoReturn for noreturn.
; CHECK-LABEL: define i32 @managed_cj_nostack(ptr %p){{.*}} gc "cangjie" {
; CHECK-NOT:   __asan_report_load4
; CHECK-NOT:   __asan_stack_malloc
; CHECK:       call ptr @llvm.stacksave.p0()
; CHECK:       call void @CJ_MCC_AsanHandleNoReturn(ptr
define i32 @managed_cj_nostack(ptr %p) gc "cangjie" {
  %buf = alloca [16 x i8], align 1
  call void @escape(ptr %buf)
  %v = load i32, ptr %p, align 4
  %cmp = icmp eq i32 %v, 0
  br i1 %cmp, label %trap, label %done
trap:
  call void @abort()
  unreachable
done:
  ret i32 %v
}

; A managed Cangjie function with address_sanitize_stack poisons stack allocas
; while still letting frontend hooks cover ordinary memory accesses.
; CHECK-LABEL: define i32 @managed_cj_stack(ptr %p){{.*}} gc "cangjie" {
; CHECK:       %MyAlloca = alloca
; CHECK-NOT:   __asan_report_load4
; CHECK:       call void @CJ_MCC_AsanHandleNoReturn(ptr
define i32 @managed_cj_stack(ptr %p) "address_sanitize_stack" gc "cangjie" {
  %buf = alloca [16 x i8], align 1
  call void @escape(ptr %buf)
  %v = load i32, ptr %p, align 4
  %cmp = icmp eq i32 %v, 0
  br i1 %cmp, label %trap, label %done
trap:
  call void @abort()
  unreachable
done:
  ret i32 %v
}
