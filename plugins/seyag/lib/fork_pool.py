"""The one place that makes a process pool: the worker count and the fork-pool runner behind
bin/session-log's run_scan and bin/price-table's scan_all. A pool that cannot be made or
breaks returns None, and the caller does the work in-process.

multiprocessing and concurrent.futures are imported inside pool_map, because an in-process
scan never needs them (about 60 ms).
"""
import itertools
import os


def worker_count(n_items, limit):
    """The pool size: min(n_items, cpus, limit), cpus as os.process_cpu_count when it exists,
    else os.cpu_count, else 1."""
    cpus = (getattr(os, "process_cpu_count", None) or os.cpu_count)() or 1
    return min(n_items, cpus, limit)


def _outcome(fn, batch):
    """fn(batch), with an exception it raises returned as a value, so pool_map can tell an error
    raised by fn apart from a failure of the pool itself."""
    try:
        return True, fn(batch)
    except Exception as e:
        return False, e


def pool_map(fn, batches, workers):
    """fn(batch) for each batch on a fork-context pool, results in batch order. Returns None when the
    pool cannot be made or breaks (OSError, ValueError, BrokenProcessPool). An exception raised by fn
    is never taken for a pool failure: the worker returns it as a value, and the first one in batch
    order is raised here. fn must be a module-level function (or a functools.partial of one)."""
    import multiprocessing
    from concurrent.futures import ProcessPoolExecutor
    from concurrent.futures.process import BrokenProcessPool

    try:
        with ProcessPoolExecutor(workers, mp_context=multiprocessing.get_context("fork")) as ex:
            outcomes = list(ex.map(_outcome, itertools.repeat(fn), batches))
    except (OSError, ValueError, BrokenProcessPool):
        return None
    for ok, value in outcomes:
        if not ok:
            raise value
    return [value for _, value in outcomes]
