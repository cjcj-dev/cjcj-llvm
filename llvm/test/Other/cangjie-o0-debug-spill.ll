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
