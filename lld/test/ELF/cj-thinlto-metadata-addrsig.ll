; REQUIRES: x86, x86-registered-target
; RUN: llc -cangjie-pipeline -opaque-pointers=0 -addrsig -filetype=obj %s -o %t.o
; RUN: llvm-readobj --addrsig %t.o | FileCheck %s --check-prefix=ADDRSIG
; RUN: opt -opaque-pointers=0 -module-summary -module-hash %s -o %t.bc
; RUN: ld.lld -shared --gc-sections --lto-O0 --mllvm=-cangjie-pipeline --mllvm=-enable-cangjie-typeinfo-elimination=false %t.bc -o %t.so
; RUN: llvm-readobj --sections %t.so | FileCheck %s --check-prefix=SECTIONS

; The two offset lists are retained in IR. Native codegen emits their entries
; in runtime metadata sections, with no symbol for the list itself. The inner
; extension table and the referenced globals still have real addresses.
; The synthetic metadata records omit type-info fields. Disable type-info
; elimination so that the ThinLTO check exercises native metadata emission.
; ADDRSIG: Addrsig [
; ADDRSIG: Sym: marker
; ADDRSIG: ]
; SECTIONS-DAG: Name: cjmeta_innerty_eds
; SECTIONS-DAG: Name: cjmeta_outerty_eds
; SECTIONS-DAG: Name: cjmeta_static_generic_ti

target datalayout = "e-m:e-p270:32:32-p271:32:32-p272:64:64-i64:64-f80:128-n8:16:32:64-S128"
target triple = "x86_64-unknown-linux-gnu"

@marker = internal global i8 0
@ext = private global i8 0 #0
@ti = private global i8 0 #1
@ExternalExtensionDefs = private global [1 x i8*] [i8* @ext] #2
@StaticGenericTIs = private global [1 x i8*] [i8* @ti] #3
@NonExternalExtensionDefs = private global [2 x i8*] [i8* @ext, i8* null] #4
@llvm.used = appending global [3 x i8*] [
  i8* bitcast ([1 x i8*]* @ExternalExtensionDefs to i8*),
  i8* bitcast ([1 x i8*]* @StaticGenericTIs to i8*),
  i8* bitcast ([2 x i8*]* @NonExternalExtensionDefs to i8*)
], section "llvm.metadata"

define i8* @entry() {
  ret i8* @marker
}

attributes #0 = { "CFileMTable" }
attributes #1 = { "CFileKlass" }
attributes #2 = { "OuterTypeExtensions" }
attributes #3 = { "CFileStaticGenericTI" }
attributes #4 = { "InnerTypeExtensions" }

!llvm.module.flags = !{!0}
!0 = !{i32 2, !"CJBC", i32 1}
