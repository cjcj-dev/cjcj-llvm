; RUN: opt -opaque-pointers -passes=cj-ir-verifier -disable-output < %s 2> %t
; RUN: count 0 < %t

target datalayout = "e-p:64:64-p1:64:64"
%Record = type { ptr addrspace(1), i64 }
%Plain = type { i32, i32 }
%ArrayLayout.Refs = type { %ArrayBase, [0 x ptr addrspace(1)] }
%ArrayBase = type { ptr, i64 }
%ArrayLayout.Plain = type { %ArrayBase, [0 x %Plain] }
@shared = global %Record zeroinitializer
@plain = constant %Plain { i32 11, i32 22 }

define void @copy_record(ptr noalias sret(%Record) %result, ptr addrspace(1) %owner) gc "cangjie" {
  %record = alloca %Record
  call void @llvm.cj.memset(ptr %record, i8 0, i64 16, i1 false)
  call void @llvm.cj.gcread.static.struct(ptr %record, ptr @shared, i64 16), !AggType !0
  %payload = getelementptr ptr, ptr addrspace(1) %owner, i32 1
  call void @llvm.cj.gcread.struct(ptr %record, ptr addrspace(1) %owner, ptr addrspace(1) %payload, i64 16), !AggType !0
  %field = getelementptr %Record, ptr %record, i32 0, i32 0
  %value = load ptr addrspace(1), ptr %field
  %slot = getelementptr %Record, ptr addrspace(1) %payload, i32 0, i32 0
  call void (ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...) @llvm.cj.gcwrite.ref(
    ptr addrspace(1) %value, ptr addrspace(1) %owner, ptr addrspace(1) %slot)
  call void @llvm.cj.gcwrite.static.struct(ptr @shared, ptr %record, i64 16), !AggType !0
  call void @llvm.memcpy.p0.p0.i64(ptr %result, ptr %record, i64 16, i1 false)
  ret void
}

define void @array_elements(ptr addrspace(1) %array, i64 %index) gc "cangjie" {
  %element = getelementptr %ArrayLayout.Plain, ptr addrspace(1) %array, i32 0, i32 1, i64 %index
  %tmp = alloca %Plain
  call void @llvm.memcpy.p0.p1.i64(ptr %tmp, ptr addrspace(1) %element, i64 8, i1 false)
  call void @llvm.memcpy.p1.p0.i64(ptr addrspace(1) %element, ptr %tmp, i64 8, i1 false)
  call void @llvm.memcpy.p1.p0.i64(ptr addrspace(1) %element, ptr @plain, i64 8, i1 false)
  ret void
}

define ptr addrspace(1) @runtime_call(ptr %typeinfo) gc "cangjie" {
  %slot = alloca ptr
  store ptr %typeinfo, ptr %slot
  %p = load ptr, ptr %slot
  %obj = call ptr addrspace(1) @CJ_MCC_NewObject(ptr %p, i32 24)
  ret ptr addrspace(1) %obj
}

define void @aggregate_cast(ptr byval(%Plain) %src) gc "cangjie" {
  %managed = addrspacecast ptr %src to ptr addrspace(1)
  call void @use_aggregate(ptr addrspace(1) %managed)
  ret void
}

define void @copy_reference_array(ptr addrspace(1) %dst, ptr addrspace(1) %src, i64 %size) gc "cangjie" {
  %d = getelementptr %ArrayLayout.Refs, ptr addrspace(1) %dst, i32 0, i32 1, i32 0
  %s = getelementptr %ArrayLayout.Refs, ptr addrspace(1) %src, i32 0, i32 1, i32 0
  call void @llvm.cj.array.copy.ref.i64(ptr addrspace(1) %dst, ptr addrspace(1) %d, ptr addrspace(1) %src, ptr addrspace(1) %s, i64 %size)
  ret void
}

; AggType describes the subobject beginning at the GEP, eight bytes into storage.
%Outer = type { i64, %Record }
@nested = global %Outer zeroinitializer
define void @nested_barrier(ptr addrspace(1) %owner) gc "cangjie" {
  %field = getelementptr i8, ptr @nested, i64 8
  call void @llvm.cj.gcwrite.struct.p0.i64(ptr addrspace(1) %owner, ptr addrspace(1) %owner, ptr %field, i64 16), !AggType !0
  ret void
}

define void @forward_record(ptr noalias sret(%Record) %out, ptr noalias %in) gc "cangjie" {
  %record = getelementptr %Record, ptr %in, i32 0
  call void @llvm.memcpy.p0.p0.i64(ptr %out, ptr %record, i64 16, i1 false)
  ret void
}

%TypeInfo = type { i64 }
@ti = external global %TypeInfo
@StringData = constant %Plain zeroinitializer

define ptr addrspace(1) @reload_typeinfo() gc "cangjie" {
  %slot = alloca ptr
  store ptr @ti, ptr %slot
  %info = load ptr, ptr %slot
  %obj = call ptr addrspace(1) @CJ_MCC_NewObject(ptr %info, i32 24)
  ret ptr addrspace(1) %obj
}

define ptr addrspace(1) @reload_string_data() gc "cangjie" {
  %slot = alloca ptr addrspace(1)
  store ptr addrspace(1) addrspacecast (ptr @StringData to ptr addrspace(1)), ptr %slot
  %ref = load ptr addrspace(1), ptr %slot
  ret ptr addrspace(1) %ref
}

define void @debug_slot() gc "cangjie" !dbg !5 {
  %s = alloca %Plain
  %slot = alloca ptr addrspace(1)
  %ref = addrspacecast ptr %s to ptr addrspace(1)
  store ptr addrspace(1) %ref, ptr %slot
  call void @llvm.dbg.declare(metadata ptr %slot, metadata !8, metadata !DIExpression()), !dbg !9
  ret void
}

define void @bitcast_forward(ptr noalias sret(%Record) %out, ptr noalias %in) gc "cangjie" {
  %record = getelementptr %Record, ptr %in, i32 0
  %src = bitcast ptr %record to ptr
  call void @llvm.memcpy.p0.p0.i64(ptr %out, ptr %src, i64 16, i1 false)
  ret void
}

define void @bitcast_subobject(ptr noalias %in) gc "cangjie" {
  %dst = alloca %Record
  call void @llvm.cj.memset(ptr %dst, i8 0, i64 16, i1 false)
  %field = getelementptr %Outer, ptr %in, i32 0, i32 1
  %src = bitcast ptr %field to ptr
  call void @llvm.memcpy.p0.p0.i64(ptr %dst, ptr %src, i64 16, i1 false)
  ret void
}

%FirstRecord = type { %Record, i64 }
define void @unannotated_first_record(ptr addrspace(1) %owner) gc "cangjie" {
  %dst = alloca %FirstRecord
  call void @llvm.cj.memset(ptr %dst, i8 0, i64 24, i1 false)
  %payload = getelementptr ptr, ptr addrspace(1) %owner, i32 1
  %src = getelementptr %Record, ptr addrspace(1) %payload, i32 0
  call void @llvm.cj.gcread.struct(ptr %dst, ptr addrspace(1) %owner, ptr addrspace(1) %src, i64 16)
  ret void
}

%RecordArray = type { [2 x %Record] }
@records = global %RecordArray zeroinitializer
define void @first_array_record() gc "cangjie" {
  call void @llvm.cj.gcwrite.static.struct(ptr @records, ptr @shared, i64 16), !AggType !0
  ret void
}

declare void @llvm.cj.array.copy.ref.i64(ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), i64)
declare void @llvm.cj.gcwrite.struct.p0.i64(ptr addrspace(1), ptr addrspace(1), ptr, i64)
declare void @llvm.dbg.declare(metadata, metadata, metadata)
declare void @use_aggregate(ptr addrspace(1))
declare ptr addrspace(1) @CJ_MCC_NewObject(ptr, i32)
declare void @llvm.cj.memset(ptr, i8, i64, i1)
declare void @llvm.cj.gcwrite.ref(ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...)
declare void @llvm.cj.gcread.struct(ptr, ptr addrspace(1), ptr addrspace(1), i64)
declare void @llvm.cj.gcread.static.struct(ptr, ptr, i64)
declare void @llvm.cj.gcwrite.static.struct(ptr, ptr, i64)
declare void @llvm.memcpy.p0.p0.i64(ptr, ptr, i64, i1)
declare void @llvm.memcpy.p0.p1.i64(ptr, ptr addrspace(1), i64, i1)
declare void @llvm.memcpy.p1.p0.i64(ptr addrspace(1), ptr, i64, i1)

!0 = !{%Record undef}

!llvm.dbg.cu = !{!1}
!llvm.module.flags = !{!4}
!1 = distinct !DICompileUnit(language: DW_LANG_C_plus_plus, file: !2, producer: "cangjie", isOptimized: false, runtimeVersion: 0, emissionKind: FullDebug)
!2 = !DIFile(filename: "slot.cj", directory: ".")
!3 = !{null}
!4 = !{i32 2, !"Debug Info Version", i32 3}
!5 = distinct !DISubprogram(name: "debug_slot", scope: !2, file: !2, line: 1, type: !6, scopeLine: 1, spFlags: DISPFlagDefinition, unit: !1)
!6 = !DISubroutineType(types: !3)
!7 = !DIBasicType(name: "object", size: 64, encoding: DW_ATE_address)
!8 = !DILocalVariable(name: "s", scope: !5, file: !2, line: 1, type: !7)
!9 = !DILocation(line: 1, column: 1, scope: !5)
