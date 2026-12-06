; RUN: opt -passes=cj-rewrite-statepoint -S %s -o %t
; RUN: FileCheck %s --check-prefix=LEAF < %t
; RUN: FileCheck %s --check-prefix=STUB < %t

target triple = "x86_64-unknown-linux-gnu"

declare i64 @strlen(i8*) "cj2c"
declare i64 @read(i32, i8*, i64) "cj2c"
declare void @free(i8*) "cj2c" "gc-leaf-function"
declare i32 @strcmp(i8*, i8*) "c2cj" "gc-leaf-function"
declare i64 @write(i32, i8*, i64) "gc-leaf-function"
declare i32 @memcmp(i8*, i8*, i64)

; Both @FastNative (which adds "gc-leaf-function") and plain TLI libc calls
; stay leaf even when a managed root is live across them.
; LEAF-LABEL: define {{.*}} @plain_libc(
; LEAF-NEXT: call i64 @write(
; LEAF-NEXT: call i32 @memcmp(
; LEAF-NEXT: call i32 @strcmp(
; LEAF-NEXT: ret i8 addrspace(1)* %root
define i8 addrspace(1)* @plain_libc(i8* %buf, i8 addrspace(1)* %root) gc "cangjie" {
  call i64 @write(i32 1, i8* %buf, i64 1)
  call i32 @memcmp(i8* %buf, i8* %buf, i64 1)
  call i32 @strcmp(i8* %buf, i8* %buf)
  ret i8 addrspace(1)* %root
}

; STUB-LABEL: define {{.*}} @foreign_libc(
; STUB: %[[STRLEN:.*]] = call token {{.*}}@llvm.cj.gc.statepoint{{.*}}@strlen{{.*}}[ "gc-live"(i8 addrspace(1)* %root) ]
; STUB: %[[R1:.*]] = call {{.*}} @llvm.cj.gc.relocate{{.*}}(token %[[STRLEN]], i32 0, i32 0)
; STUB: %[[READ:.*]] = call token {{.*}}@llvm.cj.gc.statepoint{{.*}}@read{{.*}}[ "gc-live"(i8 addrspace(1)* %[[R1]]) ]
; STUB: %[[R2:.*]] = call {{.*}} @llvm.cj.gc.relocate{{.*}}(token %[[READ]], i32 0, i32 0)
; STUB: %[[FREE:.*]] = call token {{.*}}@llvm.cj.gc.statepoint{{.*}}@free{{.*}}[ "gc-live"(i8 addrspace(1)* %[[R2]]) ]
; STUB: %[[R3:.*]] = call {{.*}} @llvm.cj.gc.relocate{{.*}}(token %[[FREE]], i32 0, i32 0)
; STUB: ret i8 addrspace(1)* %[[R3]]
define i8 addrspace(1)* @foreign_libc(i8* %buf, i8 addrspace(1)* %root) gc "cangjie" {
  call i64 @strlen(i8* %buf)
  call i64 @read(i32 0, i8* %buf, i64 1)
  call void @free(i8* %buf)
  ret i8 addrspace(1)* %root
}

; The same c2cj callee needs a transition from a cjstub caller.
; STUB-LABEL: define {{.*}} @native_to_cangjie(
; STUB: call token {{.*}}@llvm.cj.gc.statepoint{{.*}}@strcmp{{.*}}[ "gc-live"(i8 addrspace(1)* %root) ]
define i8 addrspace(1)* @native_to_cangjie(i8* %buf, i8 addrspace(1)* %root) "cjstub" gc "cangjie" {
  call i32 @strcmp(i8* %buf, i8* %buf)
  ret i8 addrspace(1)* %root
}

; A call-site-only marker also takes precedence over an explicit leaf tag.
; STUB-LABEL: define {{.*}} @foreign_callsite(
; STUB: call token {{.*}}@llvm.cj.gc.statepoint{{.*}}@memcmp{{.*}}[ "gc-live"(i8 addrspace(1)* %root) ]
define i8 addrspace(1)* @foreign_callsite(i8* %buf, i8 addrspace(1)* %root) gc "cangjie" {
  call i32 @memcmp(i8* %buf, i8* %buf, i64 1) "cj2c" "gc-leaf-function"
  ret i8 addrspace(1)* %root
}
