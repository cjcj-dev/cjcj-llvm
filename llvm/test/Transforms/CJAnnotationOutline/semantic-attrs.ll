; RUN: opt -passes='cj-annotation-outline,cj-annotation-outline' -verify-each -S %s | FileCheck %s

; Annotation outlining must dispatch strictly on "cj.anno.init",
; "cj.anno.factory", and "cj.anno.outlined" function attributes, never on
; _CAO / iiHv / _CAF / _imp symbol names.

declare i8 addrspace(1)* @llvm.cj.malloc.object(i8*, i32)
declare void @llvm.cj.gcwrite.static.ref(i8 addrspace(1)*, i8 addrspace(1)** nocapture)
declare i8 addrspace(1)* @llvm.cj.gcread.static.ref(i8 addrspace(1)** nocapture)

@slot0 = internal global i8 addrspace(1)* null
@slot1 = internal global i8 addrspace(1)* null
@slot2 = internal global i8 addrspace(1)* null
@slot3 = internal global i8 addrspace(1)* null
@sink = internal global i8 addrspace(1)* null

; Arbitrarily named inits with "cj.anno.init" ARE outlined, and the helper gets
; "cj.anno.outlined" (so a second pass run is idempotent).
; CHECK-LABEL: define internal void @plain_init_a()
; CHECK: call void @plain_init_a_imp(i8 addrspace(1)** @slot0)
; CHECK-NEXT: ret void
define internal void @plain_init_a() "cj.anno.init" gc "cangjie" {
entry:
  %0 = call i8 addrspace(1)* @llvm.cj.malloc.object(i8* null, i32 16)
  %1 = bitcast i8 addrspace(1)* %0 to i64 addrspace(1)*
  store i64 42, i64 addrspace(1)* %1, align 8
  %2 = getelementptr i64, i64 addrspace(1)* %1, i32 1
  store i64 7, i64 addrspace(1)* %2, align 8
  call void @llvm.cj.gcwrite.static.ref(i8 addrspace(1)* %0, i8 addrspace(1)** @slot0)
  ret void
}

; CHECK-LABEL: define internal void @plain_init_b()
; CHECK: call void @plain_init_a_imp(i8 addrspace(1)** @slot1)
; CHECK-NEXT: ret void
define internal void @plain_init_b() "cj.anno.init" gc "cangjie" {
entry:
  %0 = call i8 addrspace(1)* @llvm.cj.malloc.object(i8* null, i32 16)
  %1 = bitcast i8 addrspace(1)* %0 to i64 addrspace(1)*
  store i64 42, i64 addrspace(1)* %1, align 8
  %2 = getelementptr i64, i64 addrspace(1)* %1, i32 1
  store i64 7, i64 addrspace(1)* %2, align 8
  call void @llvm.cj.gcwrite.static.ref(i8 addrspace(1)* %0, i8 addrspace(1)** @slot1)
  ret void
}

; Legacy _CAO..iiHv names WITHOUT "cj.anno.init" must NOT be outlined.
; CHECK-LABEL: define internal void @_CAO_no_attr_a_iiHv()
; CHECK-NOT: _imp(
; CHECK: call i8 addrspace(1)* @llvm.cj.malloc.object
define internal void @_CAO_no_attr_a_iiHv() gc "cangjie" {
entry:
  %0 = call i8 addrspace(1)* @llvm.cj.malloc.object(i8* null, i32 16)
  %1 = bitcast i8 addrspace(1)* %0 to i64 addrspace(1)*
  store i64 99, i64 addrspace(1)* %1, align 8
  %2 = getelementptr i64, i64 addrspace(1)* %1, i32 1
  store i64 8, i64 addrspace(1)* %2, align 8
  call void @llvm.cj.gcwrite.static.ref(i8 addrspace(1)* %0, i8 addrspace(1)** @slot2)
  ret void
}

; CHECK-LABEL: define internal void @_CAO_no_attr_b_iiHv()
; CHECK-NOT: _imp(
; CHECK: call i8 addrspace(1)* @llvm.cj.malloc.object
define internal void @_CAO_no_attr_b_iiHv() gc "cangjie" {
entry:
  %0 = call i8 addrspace(1)* @llvm.cj.malloc.object(i8* null, i32 16)
  %1 = bitcast i8 addrspace(1)* %0 to i64 addrspace(1)*
  store i64 99, i64 addrspace(1)* %1, align 8
  %2 = getelementptr i64, i64 addrspace(1)* %1, i32 1
  store i64 8, i64 addrspace(1)* %2, align 8
  call void @llvm.cj.gcwrite.static.ref(i8 addrspace(1)* %0, i8 addrspace(1)** @slot3)
  ret void
}

; Arbitrarily named factories with "cj.anno.factory" ARE outlined.
; CHECK-LABEL: define void @plain_factory_a()
; CHECK: call void @plain_factory_a_imp(i8 addrspace(1)** @slot0)
; CHECK-NEXT: ret void
define void @plain_factory_a() "cj.anno.factory" gc "cangjie" {
entry:
  %local = alloca i8, align 1
  %ref = call i8 addrspace(1)* @llvm.cj.gcread.static.ref(i8 addrspace(1)** @slot0)
  call void @llvm.cj.gcwrite.static.ref(i8 addrspace(1)* %ref, i8 addrspace(1)** @sink)
  store volatile i8 1, i8* %local, align 1
  store volatile i8 2, i8* %local, align 1
  ret void
}

; CHECK-LABEL: define void @plain_factory_b()
; CHECK: call void @plain_factory_a_imp(i8 addrspace(1)** @slot1)
; CHECK-NEXT: ret void
define void @plain_factory_b() "cj.anno.factory" gc "cangjie" {
entry:
  %local = alloca i8, align 1
  %ref = call i8 addrspace(1)* @llvm.cj.gcread.static.ref(i8 addrspace(1)** @slot1)
  call void @llvm.cj.gcwrite.static.ref(i8 addrspace(1)* %ref, i8 addrspace(1)** @sink)
  store volatile i8 1, i8* %local, align 1
  store volatile i8 2, i8* %local, align 1
  ret void
}

; Legacy _CAF names WITHOUT "cj.anno.factory" must NOT be outlined.
; CHECK-LABEL: define void @_CAF_no_attr_a()
; CHECK-NOT: _imp(
; CHECK: call i8 addrspace(1)* @llvm.cj.gcread.static.ref
define void @_CAF_no_attr_a() gc "cangjie" {
entry:
  %local = alloca i8, align 1
  %ref = call i8 addrspace(1)* @llvm.cj.gcread.static.ref(i8 addrspace(1)** @slot2)
  call void @llvm.cj.gcwrite.static.ref(i8 addrspace(1)* %ref, i8 addrspace(1)** @sink)
  store volatile i8 3, i8* %local, align 1
  store volatile i8 4, i8* %local, align 1
  ret void
}

; CHECK-LABEL: define void @_CAF_no_attr_b()
; CHECK-NOT: _imp(
; CHECK: call i8 addrspace(1)* @llvm.cj.gcread.static.ref
define void @_CAF_no_attr_b() gc "cangjie" {
entry:
  %local = alloca i8, align 1
  %ref = call i8 addrspace(1)* @llvm.cj.gcread.static.ref(i8 addrspace(1)** @slot3)
  call void @llvm.cj.gcwrite.static.ref(i8 addrspace(1)* %ref, i8 addrspace(1)** @sink)
  store volatile i8 3, i8* %local, align 1
  store volatile i8 4, i8* %local, align 1
  ret void
}

; Functions already marked "cj.anno.outlined" must NOT be re-outlined even if
; they also carry "cj.anno.factory".
; CHECK-LABEL: define void @already_outlined_a()
; CHECK-NOT: _imp(
; CHECK: call i8 addrspace(1)* @llvm.cj.gcread.static.ref
define void @already_outlined_a() "cj.anno.factory" "cj.anno.outlined" gc "cangjie" {
entry:
  %local = alloca i8, align 1
  %ref = call i8 addrspace(1)* @llvm.cj.gcread.static.ref(i8 addrspace(1)** @slot0)
  call void @llvm.cj.gcwrite.static.ref(i8 addrspace(1)* %ref, i8 addrspace(1)** @sink)
  store volatile i8 5, i8* %local, align 1
  store volatile i8 6, i8* %local, align 1
  ret void
}

; CHECK-LABEL: define void @already_outlined_b()
; CHECK-NOT: _imp(
; CHECK: call i8 addrspace(1)* @llvm.cj.gcread.static.ref
define void @already_outlined_b() "cj.anno.factory" "cj.anno.outlined" gc "cangjie" {
entry:
  %local = alloca i8, align 1
  %ref = call i8 addrspace(1)* @llvm.cj.gcread.static.ref(i8 addrspace(1)** @slot1)
  call void @llvm.cj.gcwrite.static.ref(i8 addrspace(1)* %ref, i8 addrspace(1)** @sink)
  store volatile i8 5, i8* %local, align 1
  store volatile i8 6, i8* %local, align 1
  ret void
}

; CHECK-LABEL: define internal void @plain_init_a_imp(i8 addrspace(1)** %slot) local_unnamed_addr
; CHECK-SAME: #[[OUTLINED:[0-9]+]] gc "cangjie"
; CHECK-LABEL: define internal void @plain_factory_a_imp(i8 addrspace(1)** %slot0) local_unnamed_addr
; CHECK-SAME: #[[OUTLINED]] gc "cangjie"
; CHECK: attributes #[[OUTLINED]] = { noinline "cj.anno.outlined" }
