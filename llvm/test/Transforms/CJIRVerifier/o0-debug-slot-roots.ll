; RUN: split-file %s %t
; RUN: opt '-passes=default<O0>' --cangjie-pipeline -S %t/valid.ll -o %t/out.ll 2> %t/err
; RUN: FileCheck %s < %t/out.ll
; RUN: count 0 < %t/err
; RUN: opt '-passes=default<O0>' --cangjie-pipeline -disable-output %t/invalid.ll 2>&1 | FileCheck %s --check-prefix=UNKNOWN
; RUN: not --crash opt '-passes=default<O0>' --cangjie-pipeline -disable-output %t/ref.ll 2>&1 | FileCheck %s --check-prefix=REF

; Unknown provenance is a diagnostic even when opt exits successfully.
; CHECK-LABEL: define void @from_this(
; CHECK: @llvm.memcpy.p1.p0.i64
; CHECK-LABEL: define void @from_barrier(
; CHECK: @llvm.memmove.p1.p0.i64
; CHECK-LABEL: define void @from_object(
; CHECK: @llvm.memcpy.p1.p0.i64
; CHECK-LABEL: define void @from_array(
; CHECK: @llvm.memmove.p0.p1.i64

;--- valid.ll
%Plain = type { i64, i64 }
%Holder = type { ptr addrspace(1), %Plain }
%ArrayBase = type { i64 }
%ArrayLayout.Int64 = type { %ArrayBase, [0 x i64] }
@layout = external global %ArrayLayout.Int64
%TypeInfo = type { ptr, i8, i8, i16, i32, ptr, i32, i8, i8, i16, ptr, ptr, ptr, ptr, ptr, ptr, ptr, ptr }
@array.ti = global %TypeInfo { ptr null, i8 -126, i8 1, i16 0, i32 8, ptr null, i32 0, i8 8, i8 0, i16 0, ptr null, ptr null, ptr null, ptr null, ptr null, ptr null, ptr null, ptr null }, !RelatedType !0
@plain.ti = external global i8, !RelatedType !1
!0 = !{%ArrayLayout.Int64 undef}
!1 = !{%Plain undef}

define void @from_this(ptr addrspace(1) %this) gc "cangjie" {
  %slot = alloca ptr addrspace(1)
  %src = alloca %Plain
  store ptr addrspace(1) null, ptr %slot
  store ptr addrspace(1) %this, ptr %slot
  call void @poll()
  %root = load ptr addrspace(1), ptr %slot
  %payload = getelementptr ptr, ptr addrspace(1) %root, i32 1
  %dst = getelementptr %Holder, ptr addrspace(1) %payload, i32 0, i32 1
  call void @llvm.memcpy.p1.p0.i64(ptr addrspace(1) %dst, ptr %src, i64 16, i1 false)
  ret void
}

define void @from_barrier(ptr addrspace(1) %holder, i1 %take) gc "cangjie" {
  %slot = alloca ptr addrspace(1)
  %src = alloca %Plain
  store ptr addrspace(1) null, ptr %slot
  br i1 %take, label %assign, label %join
assign:
  %field = getelementptr %Holder, ptr addrspace(1) %holder, i32 0, i32 0
  %obj = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %holder, ptr addrspace(1) %field)
  store ptr addrspace(1) %obj, ptr %slot
  br label %join
join:
  call void @poll()
  %root = load ptr addrspace(1), ptr %slot
  %live = icmp ne ptr addrspace(1) %root, null
  br i1 %live, label %copy, label %exit
copy:
  %payload = getelementptr ptr, ptr addrspace(1) %root, i32 1
  %dst = getelementptr %Holder, ptr addrspace(1) %payload, i32 0, i32 1
  call void @llvm.memmove.p1.p0.i64(ptr addrspace(1) %dst, ptr %src, i64 16, i1 false)
  br label %exit
exit:
  ret void
}

define void @from_object() gc "cangjie" {
  %slot = alloca ptr addrspace(1)
  %src = alloca %Plain
  store ptr addrspace(1) null, ptr %slot
  %obj = call ptr addrspace(1) @llvm.cj.malloc.object(ptr @plain.ti, i32 16)
  store ptr addrspace(1) %obj, ptr %slot
  call void @poll()
  %root = load ptr addrspace(1), ptr %slot
  %payload = getelementptr ptr, ptr addrspace(1) %root, i32 1
  %dst = getelementptr %Plain, ptr addrspace(1) %payload, i32 0
  call void @llvm.memcpy.p1.p0.i64(ptr addrspace(1) %dst, ptr %src, i64 16, i1 false)
  ret void
}

define void @from_array() gc "cangjie" {
  %slot = alloca ptr addrspace(1)
  %dst = alloca %Plain
  %array = call ptr addrspace(1) @llvm.cj.malloc.array(ptr @array.ti, i64 2, i64 8)
  store ptr addrspace(1) %array, ptr %slot
  call void @poll()
  %root = load ptr addrspace(1), ptr %slot
  %src = getelementptr i8, ptr addrspace(1) %root, i64 16
  call void @llvm.memmove.p0.p1.i64(ptr %dst, ptr addrspace(1) %src, i64 16, i1 false)
  ret void
}

declare void @poll()
declare ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1), ptr addrspace(1))
declare ptr addrspace(1) @llvm.cj.malloc.object(ptr, i32)
declare ptr addrspace(1) @llvm.cj.malloc.array(ptr, i64, i64)
declare void @llvm.memcpy.p1.p0.i64(ptr addrspace(1), ptr, i64, i1 immarg)
declare void @llvm.memmove.p1.p0.i64(ptr addrspace(1), ptr, i64, i1 immarg)
declare void @llvm.memmove.p0.p1.i64(ptr, ptr addrspace(1), i64, i1 immarg)

;--- invalid.ll
%Plain = type { i64, i64 }
@ti = external global i8, !RelatedType !0
!0 = !{%Plain undef}

; UNKNOWN: Bare memcpy/memmove payload provenance is unknown
; UNKNOWN: in function escaped
define void @escaped() gc "cangjie" {
  %slot = alloca ptr addrspace(1)
  %src = alloca %Plain
  %obj = call ptr addrspace(1) @llvm.cj.malloc.object(ptr @ti, i32 16)
  store ptr addrspace(1) %obj, ptr %slot
  call void @escape(ptr %slot)
  %root = load ptr addrspace(1), ptr %slot
  %payload = getelementptr ptr, ptr addrspace(1) %root, i32 1
  %dst = getelementptr %Plain, ptr addrspace(1) %payload, i32 0
  call void @llvm.memcpy.p1.p0.i64(ptr addrspace(1) %dst, ptr %src, i64 16, i1 false)
  ret void
}

; UNKNOWN: Bare memcpy/memmove payload provenance is unknown
; UNKNOWN: in function mixed
define void @mixed(ptr addrspace(1) %this, i1 %cond) gc "cangjie" {
  %slot = alloca ptr addrspace(1)
  %src = alloca %Plain
  store ptr addrspace(1) %this, ptr %slot
  br label %loop
loop:
  %root = load ptr addrspace(1), ptr %slot
  %payload = getelementptr ptr, ptr addrspace(1) %root, i32 1
  %dst = getelementptr %Plain, ptr addrspace(1) %payload, i32 0
  call void @llvm.memcpy.p1.p0.i64(ptr addrspace(1) %dst, ptr %src, i64 16, i1 false)
  %interior = getelementptr i8, ptr addrspace(1) %this, i64 8
  store ptr addrspace(1) %interior, ptr %slot
  br i1 %cond, label %loop, label %exit
exit:
  ret void
}

; UNKNOWN: Bare memcpy/memmove payload provenance is unknown
; UNKNOWN: in function new_lifetime
define void @new_lifetime(ptr addrspace(1) %this) gc "cangjie" {
  %slot = alloca ptr addrspace(1)
  %src = alloca %Plain
  call void @llvm.lifetime.start.p0(i64 8, ptr %slot)
  store ptr addrspace(1) %this, ptr %slot
  call void @llvm.lifetime.end.p0(i64 8, ptr %slot)
  call void @llvm.lifetime.start.p0(i64 8, ptr %slot)
  %root = load ptr addrspace(1), ptr %slot
  %payload = getelementptr ptr, ptr addrspace(1) %root, i32 1
  %dst = getelementptr %Plain, ptr addrspace(1) %payload, i32 0
  call void @llvm.memcpy.p1.p0.i64(ptr addrspace(1) %dst, ptr %src, i64 16, i1 false)
  ret void
}

declare void @llvm.lifetime.start.p0(i64 immarg, ptr nocapture)
declare void @llvm.lifetime.end.p0(i64 immarg, ptr nocapture)
declare void @escape(ptr)
declare ptr addrspace(1) @llvm.cj.malloc.object(ptr, i32)
declare void @llvm.memcpy.p1.p0.i64(ptr addrspace(1), ptr, i64, i1 immarg)

;--- ref.ll
; A plain GEP cannot override the allocation's actual reference layout.
; REF: Bare memcpy/memmove of reference payload
; REF: in function hidden_ref
%Plain = type { i64, i64 }
%WithRef = type { i64, ptr addrspace(1) }
@layout = external global %WithRef
@ti = external global i8, !RelatedType !0
!0 = !{%WithRef undef}

define void @hidden_ref() gc "cangjie" {
  %slot = alloca ptr addrspace(1)
  %src = alloca %Plain
  %obj = call ptr addrspace(1) @llvm.cj.malloc.object(ptr @ti, i32 16)
  store ptr addrspace(1) %obj, ptr %slot
  %root = load ptr addrspace(1), ptr %slot
  %payload = getelementptr ptr, ptr addrspace(1) %root, i32 1
  %dst = getelementptr %Plain, ptr addrspace(1) %payload, i32 0
  call void @llvm.memcpy.p1.p0.i64(ptr addrspace(1) %dst, ptr %src, i64 16, i1 false)
  ret void
}

declare ptr addrspace(1) @llvm.cj.malloc.object(ptr, i32)
declare void @llvm.memcpy.p1.p0.i64(ptr addrspace(1), ptr, i64, i1 immarg)
