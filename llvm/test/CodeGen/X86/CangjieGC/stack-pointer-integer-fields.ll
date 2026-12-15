; RUN: llc -O2 -cangjie-pipeline -mtriple=x86_64-unknown-linux-gnu -filetype=obj %s -o %t
; RUN: llc -O2 -cangjie-pipeline -mtriple=x86_64-unknown-linux-gnu -stop-after=cangjie-stack-pointer-inserter %s -o - | FileCheck %s

%Record = type { i32, i32, i32, ptr }

declare void @consume(ptr)
declare token @llvm.cj.gc.statepoint(...)

; Both copies use a 64-bit GPR. Only the last field holds a stack address.
; CHECK-LABEL: name: copy_fields
; CHECK: MOV64mr %stack.0.dst, 1, $noreg, 4,
; CHECK: MOV64mr %stack.0.dst, 1, $noreg, 16,
; CHECK: STATEPOINT 0,{{.*}} 2, 1, 1, 24, %stack.0.dst, 16, csr
define void @copy_fields(ptr %src) gc "cangjie" !cj.param.layouts !0 {
  %dst = alloca %Record, align 8
  %src.ints = getelementptr inbounds %Record, ptr %src, i64 0, i32 1
  %dst.ints = getelementptr inbounds %Record, ptr %dst, i64 0, i32 1
  %ints = load <2 x i32>, ptr %src.ints, align 4
  store <2 x i32> %ints, ptr %dst.ints, align 4
  %src.ptr = getelementptr inbounds %Record, ptr %src, i64 0, i32 3
  %dst.ptr = getelementptr inbounds %Record, ptr %dst, i64 0, i32 3
  %p = load ptr, ptr %src.ptr
  store ptr %p, ptr %dst.ptr
  %s = call token (...) @llvm.cj.gc.statepoint(i64 0, i32 0, ptr @consume, i32 1, i32 0, ptr %dst)
  ret void
}

; A pointer load at the same byte offset still carries an address. Its
; destination in this frame is a naturally aligned pointer slot.
; CHECK-LABEL: name: punned_pointer
; CHECK: STATEPOINT 0,{{.*}} 2, 1, 1, 8, %stack.0.dst, 0, csr
define void @punned_pointer(ptr %src) gc "cangjie" !cj.param.layouts !0 {
  %dst = alloca ptr, align 8
  %src.field = getelementptr inbounds %Record, ptr %src, i64 0, i32 1
  %p = load ptr, ptr %src.field, align 4
  store ptr %p, ptr %dst
  %s = call token (...) @llvm.cj.gc.statepoint(i64 0, i32 0, ptr @consume, i32 1, i32 0, ptr %dst)
  ret void
}

!0 = !{i32 0, %Record undef}
