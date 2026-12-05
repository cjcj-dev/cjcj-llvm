; RUN: opt -opaque-pointers -passes=cj-rssce -verify-each -S %s | FileCheck %s

%Pair = type { i64, i64 }
%Rows = type { [4 x %Pair] }
declare void @llvm.memcpy.p0.p0.i64(ptr, ptr, i64, i1 immarg)
declare i64 @consume(ptr) readonly

; CHECK-LABEL: @outer_offset(
; CHECK: call i64 @consume(ptr %dst)
define i64 @outer_offset(i64 %i, i64 %j) {
  %src = alloca %Rows
  %dst = alloca %Pair
  %a = getelementptr %Rows, ptr %src, i64 0, i32 0, i64 %i, i32 0
  %b = getelementptr %Rows, ptr %src, i64 0, i32 0, i64 %i, i32 1
  %next = getelementptr i8, ptr %b, i64 16
  %tail = getelementptr i8, ptr %dst, i64 8
  call void @llvm.memcpy.p0.p0.i64(ptr %dst, ptr %a, i64 8, i1 false)
  call void @llvm.memcpy.p0.p0.i64(ptr %tail, ptr %next, i64 8, i1 false)
  %r = call i64 @consume(ptr %dst)
  ret i64 %r
}

; CHECK-LABEL: @different_rows(
; CHECK: call i64 @consume(ptr %dst)
define i64 @different_rows(i64 %i, i64 %j) {
  %src = alloca %Rows
  %dst = alloca %Pair
  %a = getelementptr %Pair, ptr %src, i64 %i, i32 0
  %b = getelementptr %Pair, ptr %src, i64 %j, i32 1
  %tail = getelementptr i8, ptr %dst, i64 8
  call void @llvm.memcpy.p0.p0.i64(ptr %dst, ptr %a, i64 8, i1 false)
  call void @llvm.memcpy.p0.p0.i64(ptr %tail, ptr %b, i64 8, i1 false)
  %r = call i64 @consume(ptr %dst)
  ret i64 %r
}

; CHECK-LABEL: @variable_destination(
; CHECK: call i64 @consume(ptr %dst)
define i64 @variable_destination(i64 %i, i64 %j) {
  %src = alloca %Rows
  %dst = alloca %Pair
  %a = getelementptr %Rows, ptr %src, i64 0, i32 0, i64 %i, i32 0
  %b = getelementptr %Rows, ptr %src, i64 0, i32 0, i64 %i, i32 1
  %base = getelementptr i8, ptr %dst, i64 %j
  %tail = getelementptr i8, ptr %base, i64 8
  call void @llvm.memcpy.p0.p0.i64(ptr %dst, ptr %a, i64 8, i1 false)
  call void @llvm.memcpy.p0.p0.i64(ptr %tail, ptr %b, i64 8, i1 false)
  %r = call i64 @consume(ptr %dst)
  ret i64 %r
}

; CHECK-LABEL: @contiguous(
; CHECK: call i64 @consume(ptr %a)
define i64 @contiguous(i64 %i, i64 %j) {
  %src = alloca %Rows
  %dst = alloca %Pair
  %a = getelementptr %Rows, ptr %src, i64 0, i32 0, i64 %i, i32 0
  %b = getelementptr %Rows, ptr %src, i64 0, i32 0, i64 %i, i32 1
  %tail = getelementptr i8, ptr %dst, i64 8
  call void @llvm.memcpy.p0.p0.i64(ptr %dst, ptr %a, i64 8, i1 false)
  call void @llvm.memcpy.p0.p0.i64(ptr %tail, ptr %b, i64 8, i1 false)
  %r = call i64 @consume(ptr %dst)
  ret i64 %r
}
