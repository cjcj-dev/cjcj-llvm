; RUN: opt --opaque-pointers -passes=cj-runtime-lowering -verify-each -S %s | FileCheck %s

%TypeInfo = type { ptr, i8, i8, i16, i32, ptr, i32, i8, i8, i16, ptr, ptr, ptr, ptr, ptr, ptr, ptr, ptr }
%ExtensionDef = type { i32, i8, i8, i16, ptr, ptr, ptr, ptr }
@layout = external global %TypeInfo
@extension = external global %ExtensionDef

declare ptr addrspace(1) @llvm.cj.malloc.object(ptr, i32)
declare i1 @llvm.cj.is.reference(ptr)
declare i1 @llvm.cj.is.typeinfo.equal(ptr, ptr)
declare ptr @llvm.cj.get.vtable.func(ptr, i64, i64, ptr)

; CHECK-LABEL: define ptr addrspace(1) @allocate(
; CHECK: getelementptr inbounds %TypeInfo, ptr %ti, i32 0, i32 4
; CHECK-NEXT: %[[SIZE:.*]] = load i32,
; CHECK: add i32 %[[SIZE]], 15
; CHECK: call {{.*}}@CJ_MCC_NewObject(ptr %ti, i32 %
define ptr addrspace(1) @allocate(ptr %ti) {
  %obj = call ptr addrspace(1) @llvm.cj.malloc.object(ptr %ti, i32 0)
  ret ptr addrspace(1) %obj
}

; CHECK-LABEL: define i1 @compare(
; CHECK: getelementptr %TypeInfo, ptr %a, i32 0, i32 1
; CHECK: load i8,
; CHECK: getelementptr inbounds %TypeInfo, ptr %a, i32 0, i32 6
; CHECK: getelementptr inbounds %TypeInfo, ptr %b, i32 0, i32 6
define i1 @compare(ptr %a, ptr %b) {
  %ref = call i1 @llvm.cj.is.reference(ptr %a)
  %eq = call i1 @llvm.cj.is.typeinfo.equal(ptr %a, ptr %b)
  %both = and i1 %eq, %ref
  ret i1 %both
}

; CHECK-LABEL: define ptr @method(
; CHECK: getelementptr i8, ptr %ti, i32
; CHECK: load ptr,
; CHECK: getelementptr ptr, ptr {{.*}}, i64 1
; CHECK: call void @CJ_MCC_UpdateVMT
; CHECK: getelementptr { i32, i8, i8, i16, ptr, ptr, ptr, ptr }, ptr {{.*}}, i64 0, i32 7
; CHECK: getelementptr ptr, ptr {{.*}}, i64 2
; CHECK: load ptr,
define ptr @method(ptr %ti, ptr %iface) {
  %fn = call ptr @llvm.cj.get.vtable.func(ptr %ti, i64 1, i64 2, ptr %iface)
  ret ptr %fn
}

%ArrayLayout.refArray = type { i64, [0 x ptr addrspace(1)] }
@refs = global %TypeInfo { ptr null, i8 -126, i8 1, i16 0, i32 8, ptr null, i32 0, i8 8, i8 0, i16 0, ptr null, ptr null, ptr null, ptr null, ptr null, ptr null, ptr null, ptr null }, !RelatedType !0
declare ptr addrspace(1) @llvm.cj.malloc.array(ptr, i64, i64)
declare ptr addrspace(1) @llvm.cj.malloc.local.array(ptr, i64, i64)

; CHECK-LABEL: define ptr addrspace(1) @arrays(
; CHECK: call {{.*}}@CJ_MCC_NewObjArray(ptr @refs,
; CHECK: call {{.*}}@CJ_MCC_NewLocalObjArray(ptr @refs,
define ptr addrspace(1) @arrays() {
  %heap = call ptr addrspace(1) @llvm.cj.malloc.array(ptr @refs, i64 1, i64 8)
  %local = call ptr addrspace(1) @llvm.cj.malloc.local.array(ptr @refs, i64 2, i64 8)
  ret ptr addrspace(1) %local
}
!0 = !{%ArrayLayout.refArray undef}
