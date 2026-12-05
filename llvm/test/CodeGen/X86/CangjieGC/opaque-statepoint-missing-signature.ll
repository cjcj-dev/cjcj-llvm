; RUN: not opt -opaque-pointers -passes=verify -disable-output %s 2>&1 | FileCheck %s

declare token @llvm.cj.gc.statepoint(...)
declare i32 @llvm.cj.gc.result.i32(token)

define i32 @missing_type(ptr %callee) gc "cangjie" {
; CHECK: gc.statepoint callee must have a function type
; CHECK: gc.result statepoint has no callee function type
  %sp = call token (...) @llvm.cj.gc.statepoint(i64 0, i32 0, ptr %callee, i32 0, i32 0)
  %result = call i32 @llvm.cj.gc.result.i32(token %sp)
  ret i32 %result
}
