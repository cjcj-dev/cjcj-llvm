; RUN: opt -S -mtriple=x86_64-unknown-linux-gnu -passes=rewrite-statepoints-for-gc < %s | FileCheck %s

; Calls carrying "cj2c" lower through CJ_MCC_C2NStub, which enters a
; saferegion. Even when the callee name matches a TargetLibraryInfo libcall
; (such as malloc or read), callsGCLeafFunction must return false so the call
; is rewritten into a GC statepoint.

declare ptr @malloc(i64) "cj2c"
declare i64 @read(i32, ptr, i64)
declare ptr @calloc(i64, i64)

define ptr @test_cj2c_callee(i64 %n) gc "statepoint-example" {
; CHECK-LABEL: define ptr @test_cj2c_callee(
; CHECK:       call token (i64, i32, ptr, i32, i32, ...) @llvm.experimental.gc.statepoint.p0({{.*}}@malloc, i32 1, i32 0, i64 %n,
; CHECK:       call ptr @llvm.experimental.gc.result.p0(
  %p = call ptr @malloc(i64 %n)
  ret ptr %p
}

define i64 @test_cj2c_callsite(i32 %fd, ptr %buf, i64 %n) gc "statepoint-example" {
; CHECK-LABEL: define i64 @test_cj2c_callsite(
; CHECK:       call token (i64, i32, ptr, i32, i32, ...) @llvm.experimental.gc.statepoint.p0({{.*}}@read, i32 3, i32 0, i32 %fd, ptr %buf, i64 %n,
; CHECK:       call i64 @llvm.experimental.gc.result.i64(
  %r = call i64 @read(i32 %fd, ptr %buf, i64 %n) "cj2c"
  ret i64 %r
}

; Negative control: an ordinary libcall without "cj2c" remains GC-leaf.
define ptr @test_plain_libcall(i64 %n) gc "statepoint-example" {
; CHECK-LABEL: define ptr @test_plain_libcall(
; CHECK-NOT:   gc.statepoint
; CHECK:       %p = call ptr @calloc(i64 1, i64 %n)
; CHECK-NEXT:  ret ptr %p
  %p = call ptr @calloc(i64 1, i64 %n)
  ret ptr %p
}
