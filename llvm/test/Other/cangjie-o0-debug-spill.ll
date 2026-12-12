; RUN: opt '-passes=default<O0>' --cangjie-pipeline -S %s | FileCheck %s --check-prefix=O0 --implicit-check-not=llvm.dbg.value
; RUN: opt '-passes=default<O2>' --cangjie-pipeline -debug-pass-manager -S %s 2>&1 | FileCheck %s --check-prefix=O2

; The declared class is larger than its reference, so mem2reg would emit
; dbg.value(undef). Keep the slot visible to both GDB and the GC at O0.
; O0-LABEL: define ptr addrspace(1) @update(
; O0: %slot = alloca ptr addrspace(1)
; O0: call void @llvm.dbg.declare(metadata ptr %slot, metadata !{{[0-9]+}}, metadata !DIExpression(DW_OP_deref))
; O0: @llvm.cj.gc.statepoint({{.*}}@safepoint{{.*}}"struct-live"(ptr %slot)
; O0: load ptr addrspace(1), ptr %slot
; O0: ret ptr addrspace(1)

; O2: Running pass: CJAllocationSizeCheck
; O2: Running pass: PromotePass on update
; O2: Running pass: CJIRVerifier
; O2-LABEL: define ptr addrspace(1) @update(
; O2-NOT: alloca ptr addrspace(1)
; O2-NOT: @llvm.dbg.declare
; O2: ret ptr addrspace(1)

define ptr addrspace(1) @update() gc "cangjie" !dbg !4 {
entry:
  %slot = alloca ptr addrspace(1), align 8
  %obj = call ptr addrspace(1) @make(), !dbg !8
  store ptr addrspace(1) %obj, ptr %slot, align 8
  call void @llvm.dbg.declare(metadata ptr %slot, metadata !7, metadata !DIExpression(DW_OP_deref)), !dbg !8
  call void @safepoint(), !dbg !8
  %ref = load ptr addrspace(1), ptr %slot, align 8
  ret ptr addrspace(1) %ref
}

declare ptr addrspace(1) @make()
declare void @safepoint()
declare void @llvm.dbg.declare(metadata, metadata, metadata)

; The store and load are correlated, but liveness also reaches the other arm.
; O0-LABEL: define void @conditional(
; O0: %slot = alloca ptr addrspace(1)
; O0-NEXT: store ptr addrspace(1) null, ptr %slot
; O0: else:
; O0: @llvm.cj.gc.statepoint({{.*}}@safepoint{{.*}}"struct-live"(ptr %slot)
define void @conditional(i1 %take, ptr addrspace(1) %obj) gc "cangjie" {
entry:
  %slot = alloca ptr addrspace(1)
  br i1 %take, label %init, label %else
init:
  store ptr addrspace(1) %obj, ptr %slot
  br label %join
else:
  call void @safepoint()
  br label %join
join:
  br i1 %take, label %use, label %exit
use:
  %ref = load ptr addrspace(1), ptr %slot
  call void @consume(ptr addrspace(1) %ref)
  br label %exit
exit:
  ret void
}

; O0-LABEL: define void @loop_carried(
; O0: %slot = alloca ptr addrspace(1)
; O0-NEXT: store ptr addrspace(1) null, ptr %slot
; O0: @llvm.cj.gc.statepoint({{.*}}@safepoint{{.*}}"struct-live"(ptr %slot)
; O0: store ptr addrspace(1) %{{.*}}, ptr %slot
define void @loop_carried(i32 %count) gc "cangjie" {
entry:
  %slot = alloca ptr addrspace(1)
  call void @safepoint()
  br label %loop
loop:
  %i = phi i32 [ 0, %entry ], [ %next, %init ]
  %first = icmp eq i32 %i, 0
  br i1 %first, label %init, label %use
use:
  %ref = load ptr addrspace(1), ptr %slot
  call void @consume(ptr addrspace(1) %ref)
  br label %init
init:
  %obj = call ptr addrspace(1) @make()
  store ptr addrspace(1) %obj, ptr %slot
  %next = add i32 %i, 1
  %again = icmp ult i32 %next, %count
  br i1 %again, label %loop, label %exit
exit:
  ret void
}

; O0-LABEL: define void @catch_path(
; O0: %slot = alloca ptr addrspace(1)
; O0-NEXT: store ptr addrspace(1) null, ptr %slot
; O0: invoke token {{.*}}@llvm.cj.gc.statepoint({{.*}}@make
; O0: landingpad
; O0: @llvm.cj.gc.statepoint({{.*}}@safepoint{{.*}}"struct-live"(ptr %slot)
define void @catch_path() gc "cangjie" personality ptr @personality {
entry:
  %slot = alloca ptr addrspace(1)
  %obj = invoke ptr addrspace(1) @make() to label %init unwind label %catch
init:
  store ptr addrspace(1) %obj, ptr %slot
  br label %join
catch:
  %lp = landingpad token cleanup
  call void @safepoint()
  br label %join
join:
  %ok = phi i1 [ true, %init ], [ false, %catch ]
  br i1 %ok, label %use, label %exit
use:
  %ref = load ptr addrspace(1), ptr %slot
  call void @consume(ptr addrspace(1) %ref)
  br label %exit
exit:
  ret void
}

; A null store in a later block is a real assignment, not an initializer.
; O0-LABEL: define void @restart(
; O0: call void @llvm.lifetime.start.p0(i64 8, ptr %slot)
; O0-NEXT: store ptr addrspace(1) null, ptr %slot
; O0: @llvm.cj.gc.statepoint({{.*}}@safepoint{{.*}}"struct-live"(ptr %slot)
; O0: clear:
; O0-NEXT: store ptr addrspace(1) null, ptr %slot
define void @restart(i1 %take, i1 %reset, ptr addrspace(1) %obj) gc "cangjie" {
entry:
  %slot = alloca ptr addrspace(1)
  call void @llvm.lifetime.start.p0(i64 8, ptr %slot)
  br i1 %take, label %init, label %else
init:
  store ptr addrspace(1) %obj, ptr %slot
  br label %join
else:
  call void @safepoint()
  br label %join
join:
  br i1 %reset, label %clear, label %use
clear:
  store ptr addrspace(1) null, ptr %slot
  br label %use
use:
  %ref = load ptr addrspace(1), ptr %slot
  call void @consume(ptr addrspace(1) %ref)
  call void @llvm.lifetime.end.p0(i64 8, ptr %slot)
  ret void
}

%Plain = type { i64, i64 }
; O0-LABEL: define void @copy_payload(
; O0: store ptr addrspace(1) null, ptr %slot
; O0-NOT: store ptr addrspace(1) null, ptr %slot
; O0: @llvm.cj.gc.statepoint({{.*}}@safepoint{{.*}}"struct-live"(ptr %slot)
; O0: %ref = load ptr addrspace(1), ptr %slot
; O0: @llvm.memcpy.p1.p0.i64
define void @copy_payload(ptr addrspace(1) %this) gc "cangjie" {
entry:
  %slot = alloca ptr addrspace(1)
  %src = alloca %Plain
  store ptr addrspace(1) null, ptr %slot
  store ptr addrspace(1) %this, ptr %slot
  call void @safepoint()
  %ref = load ptr addrspace(1), ptr %slot
  %payload = getelementptr ptr, ptr addrspace(1) %ref, i32 1
  %dst = getelementptr %Plain, ptr addrspace(1) %payload, i32 0
  call void @llvm.memcpy.p1.p0.i64(ptr addrspace(1) %dst, ptr %src, i64 16, i1 false)
  ret void
}

declare void @consume(ptr addrspace(1))
declare i32 @personality()
declare void @llvm.lifetime.start.p0(i64 immarg, ptr nocapture)
declare void @llvm.lifetime.end.p0(i64 immarg, ptr nocapture)
declare void @llvm.memcpy.p1.p0.i64(ptr addrspace(1), ptr, i64, i1 immarg)

!llvm.dbg.cu = !{!0}
!llvm.module.flags = !{!2}
!0 = distinct !DICompileUnit(language: DW_LANG_C, file: !1, producer: "test", isOptimized: false, runtimeVersion: 0, emissionKind: FullDebug)
!1 = !DIFile(filename: "test.cj", directory: "/")
!2 = !{i32 2, !"Debug Info Version", i32 3}
!3 = !DISubroutineType(types: !5)
!4 = distinct !DISubprogram(name: "update", scope: !1, file: !1, line: 1, type: !3, scopeLine: 1, spFlags: DISPFlagDefinition, unit: !0)
!5 = !{}
!6 = distinct !DICompositeType(tag: DW_TAG_class_type, name: "Object", file: !1, size: 256, flags: DIFlagTypePassByReference)
!7 = !DILocalVariable(name: "obj", scope: !4, file: !1, line: 1, type: !6)
!8 = !DILocation(line: 2, column: 3, scope: !4)
