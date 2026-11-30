/* Single-TU mimalloc wrapper for Cangjie LLVM tools (opt, llc, lld) on Unix
 * (tested with mimalloc v3.7.1, also compatible with v2.x).
 *
 * Build modes (configured by llvm/cmake/modules/CJMimalloc.cmake):
 *   1. Linux (x64/aarch64): OBJECT library cj_mimalloc_obj with
 *      -DMI_MALLOC_OVERRIDE=1, linked exclusively into opt/llc/lld (never
 *      into libLLVM-15.so). Exports malloc/free/operator new/delete/mi_malloc
 *      and malloc_trim via default visibility + ENABLE_EXPORTS.
 *   2. macOS (arm64/x64): OBJECT library cj_mimalloc_obj with
 *      -DMI_MALLOC_OVERRIDE=1 -DMI_OSX_ZONE=1 -DMI_OSX_INTERPOSE=0, linked
 *      exclusively into opt/llc/lld (never into libLLVM.dylib). Registers
 *      mimalloc as the default malloc_zone via alloc-override-zone.c.
 *   Windows / MinGW is not supported (CJMimalloc.cmake skips it).
 */

/* Guard against upstream `#ifdef MI_OSX_INTERPOSE` when -DMI_OSX_INTERPOSE=0. */
#if defined(MI_OSX_INTERPOSE) && (MI_OSX_INTERPOSE == 0)
#undef MI_OSX_INTERPOSE
#endif

/* Standalone compiler tool: skip redundant
 * mi_collect(true) madvise sweep in atexit(mi_process_done) right before
 * process termination (v3.7.1 src/heap/process.c:825). MIMALLOC_SHOW_STATS=1
 * still prints full statistics in mi_process_done. */
#ifndef MI_SKIP_COLLECT_ON_EXIT
#define MI_SKIP_COLLECT_ON_EXIT 1
#endif

/* Inspect MI_MALLOC_VERSION before including static.c. */
#include "mimalloc.h"

#if defined(__linux__) && (!defined(MI_MALLOC_VERSION) || (MI_MALLOC_VERSION < 30000))
/* mimalloc v2.x compat: prevent _mi_prim_mem_init from disabling THP
 * process-wide when mi_option_allow_large_os_pages=0. In v3.7.1+ upstream
 * fixed prctl(PR_GET_THP_DISABLE, 0, ...) and gates it on mi_option_allow_thp. */
#include <linux/prctl.h>
#include <sys/prctl.h>
#ifdef PR_GET_THP_DISABLE
#undef PR_GET_THP_DISABLE
#endif
#endif

#include "static.c"

/* Configure LLVM-tool defaults while preserving MIMALLOC_* env var overrides:
 * mi_option_set_default() only updates options not set by the environment
 * (v3.7.1 src/util/options.c:384-391). */
__attribute__((constructor(101)))
static void cj_mimalloc_tool_configure_defaults(void) {
  mi_option_set_default(mi_option_purge_delay, 200);
  mi_option_set_default(mi_option_purge_decommits, 1);
  mi_option_set_default(mi_option_allow_large_os_pages, 0);
#if defined(MI_MALLOC_VERSION) && (MI_MALLOC_VERSION >= 30000)
  mi_option_set_default(mi_option_allow_thp, 1);
  mi_option_set_default(mi_option_arena_eager_commit, 2);
#else
  mi_option_set_default(mi_option_abandoned_page_purge, 1);
  mi_option_set_default(mi_option_eager_commit, 1);
#endif
}

#if defined(__linux__) && defined(MI_MALLOC_OVERRIDE)
/* mimalloc v3.7.1 src/alloc/alloc-override.c does not define glibc's
 * malloc_trim. Export it explicitly so any glibc malloc_trim(0) call inside
 * LLVM tools or loaded libraries actively returns idle pages to the OS. */
__attribute__((visibility("default")))
int malloc_trim(size_t pad) {
  (void)pad;
  mi_collect(true);
  return 1;
}
#endif
