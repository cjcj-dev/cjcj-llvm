; RUN: llc -mtriple=x86_64-unknown-linux-gnu -cangjie-pipeline %s -o - | FileCheck %s

declare void @callee()
declare token @llvm.cj.gc.statepoint(...)
declare i8* @helper(i8*) "gc-leaf-function"
declare i8* @memcpy(i8*, i8*, i64) "gc-leaf-function"
declare void @take(i8*)
declare void @take_object(i8 addrspace(1)*) "gc-leaf-function"

; Choosing an address loses the identity of the destination FI.
; CHECK: .org .Lmethod_desc.{{.*}}indirect+28, 0
; CHECK-NEXT: .long 1{{$}}
define void @indirect(i8* %out, i1 %cond) gc "cangjie" {
  %a = alloca i8*, align 8
  %b = alloca i8*, align 8
  %dst = select i1 %cond, i8** %a, i8** %b
  store volatile i8* %out, i8** %dst
  %t = call token (...) @llvm.cj.gc.statepoint(i64 0, i32 0, void ()* @callee, i32 0, i32 0)
  ret void
}

; CHECK: .org .Lmethod_desc.{{.*}}indexed+28, 0
; CHECK-NEXT: .long 1{{$}}
define void @indexed(i8* %out, i64 %i) gc "cangjie" {
  %a = alloca [8 x i8*], align 8
  %dst = getelementptr [8 x i8*], [8 x i8*]* %a, i64 0, i64 %i
  store volatile i8* %out, i8** %dst
  %t = call token (...) @llvm.cj.gc.statepoint(i64 0, i32 0, void ()* @callee, i32 0, i32 0)
  ret void
}

; CHECK: .org .Lmethod_desc.{{.*}}vector_copy+28, 0
; CHECK-NEXT: .long 1{{$}}
define <2 x i64> @vector_copy(i8* %out) gc "cangjie" {
  %a = alloca <2 x i64>, align 16
  %p = bitcast <2 x i64>* %a to i8**
  store volatile i8* %out, i8** %p
  %v = load volatile <2 x i64>, <2 x i64>* %a
  %t = call token (...) @llvm.cj.gc.statepoint(i64 0, i32 0, void ()* @callee, i32 0, i32 0)
  ret <2 x i64> %v
}

; A full-width vector overwrite through a potential stack address.
; CHECK: .org .Lmethod_desc.{{.*}}vector_store+28, 0
; CHECK-NEXT: .long 1{{$}}
define void @vector_store(<2 x i64>* %dst) gc "cangjie" {
  store volatile <2 x i64> zeroinitializer, <2 x i64>* %dst
  %t = call token (...) @llvm.cj.gc.statepoint(i64 0, i32 0, void ()* @callee, i32 0, i32 0)
  ret void
}

; The callee can copy pointers into the byte buffer and return its address.
; CHECK: .org .Lmethod_desc.{{.*}}copy_bytes+28, 0
; CHECK-NEXT: .long 1{{$}}
define i8* @copy_bytes(i8* %src, i64 %len) gc "cangjie" {
  %buf = alloca [32 x i8], align 8
  %dst = getelementptr [32 x i8], [32 x i8]* %buf, i64 0, i64 0
  %p = call i8* @memcpy(i8* %dst, i8* %src, i64 %len)
  %t = call token (...) @llvm.cj.gc.statepoint(i64 0, i32 0, void ()* @callee, i32 0, i32 0)
  ret i8* %p
}

; CHECK: .org .Lmethod_desc.{{.*}}leaf_call+28, 0
; CHECK-NEXT: .long 1{{$}}
define i8* @leaf_call(i8* %out) gc "cangjie" {
  %p = call i8* @helper(i8* %out)
  %t = call token (...) @llvm.cj.gc.statepoint(i64 0, i32 0, void ()* @callee, i32 0, i32 0)
  ret i8* %p
}

; CHECK: .org .Lmethod_desc.{{.*}}managed_call+28, 0
; CHECK-NEXT: .long 1{{$}}
define void @managed_call(i8* %out) gc "cangjie" {
  %t = call token (...) @llvm.cj.gc.statepoint(i64 0, i32 0, void (i8*)* @take, i32 1, i32 0, i8* %out)
  ret void
}

; A canonical GC object argument cannot point into an ancestor frame.
; CHECK: .org .Lmethod_desc.{{.*}}object_call+28, 0
; CHECK-NEXT: .long 3{{$}}
define void @object_call(i8 addrspace(1)* %obj) gc "cangjie" {
  call void @take_object(i8 addrspace(1)* %obj)
  %t = call token (...) @llvm.cj.gc.statepoint(i64 0, i32 0, void ()* @callee, i32 0, i32 0)
  ret void
}

!llvm.module.flags = !{!0}
!0 = !{i32 1, !"Cangjie_PACKAGE_ID", !"strict"}
