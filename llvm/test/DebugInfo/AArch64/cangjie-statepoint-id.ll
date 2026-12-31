; RUN: llc -mtriple=aarch64-linux-gnu -O2 -cj-safepoint-outline < %s | FileCheck %s
; RUN: llc -mtriple=aarch64-linux-gnu -O2 -cj-safepoint-outline -filetype=obj < %s | llvm-readobj --stackmap - | FileCheck %s --check-prefix=MAP

; ID 4 is a safepoint stub only for the Cangjie GC. In a standard statepoint
; function the call starts the body and must have an ordinary stack map.
; CHECK-LABEL: standard:
; CHECK: .loc 1 2 3 prologue_end
; CHECK: bl callee
; MAP: Num Records: 1
; MAP: Record ID: 4,
declare void @callee()
declare token @llvm.experimental.gc.statepoint.p0(i64, i32, ptr, i32, i32, ...)

define void @standard() "frame-pointer"="all" gc "statepoint-example" !dbg !4 {
  %s = call token (i64, i32, ptr, i32, i32, ...) @llvm.experimental.gc.statepoint.p0(
      i64 4, i32 0, ptr elementtype(void ()) @callee, i32 0, i32 0, i32 0, i32 0), !dbg !6
  ret void, !dbg !7
}

; The same ID in a Cangjie function is still skipped for prologue_end.
; CHECK-LABEL: managed:
; CHECK-NOT: prologue_end
; CHECK: bl callee
; CHECK: .loc 1 7 1 prologue_end
define void @managed() "frame-pointer"="all" gc "cangjie" !dbg !8 {
  %s = call token (i64, i32, ptr, i32, i32, ...) @llvm.experimental.gc.statepoint.p0(
      i64 4, i32 0, ptr elementtype(void ()) @callee, i32 0, i32 0, i32 0, i32 0), !dbg !9
  ret void, !dbg !10
}

!llvm.dbg.cu = !{!0}
!llvm.module.flags = !{!2}
!0 = distinct !DICompileUnit(language: DW_LANG_C, file: !1, producer: "test", isOptimized: true, runtimeVersion: 0, emissionKind: FullDebug)
!1 = !DIFile(filename: "test.c", directory: "/")
!2 = !{i32 2, !"Debug Info Version", i32 3}
!4 = distinct !DISubprogram(name: "standard", scope: !1, file: !1, line: 1, type: !5, scopeLine: 1, spFlags: DISPFlagDefinition, unit: !0)
!5 = !DISubroutineType(types: !{})
!6 = !DILocation(line: 2, column: 3, scope: !4)
!7 = !DILocation(line: 3, column: 1, scope: !4)
!8 = distinct !DISubprogram(name: "managed", scope: !1, file: !1, line: 5, type: !5, scopeLine: 5, spFlags: DISPFlagDefinition, unit: !0)
!9 = !DILocation(line: 6, column: 3, scope: !8)
!10 = !DILocation(line: 7, column: 1, scope: !8)
