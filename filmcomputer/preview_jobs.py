"""Background preview lanes for the desktop's single request/response pipe."""
from concurrent.futures import ThreadPoolExecutor, CancelledError
from copy import copy
from threading import Event


class PreviewJobs:
    """Share immutable input pixels, never the current edit or output paths."""

    def __init__(self, desk):
        self.desk = desk
        self.pools = {}
        self.running = {}

    def _cancel(self, lane):
        if lane in self.running:
            _, stop, future = self.running.pop(lane)
            stop.set()
            future.cancel()

    def close(self):
        for lane, pool in self.pools.items():
            self._cancel(lane)
            pool.shutdown(cancel_futures=True)

    def execute(self, request):
        if 'job' not in request:
            if request.get('mode') in ('trim', 'export'):
                for lane in list(self.running):
                    self._cancel(lane)
            return self.desk.execute(request)
        token = request['job']
        if not isinstance(token, str) or not token:
            raise ValueError('Missing preview identifier')
        mode = request.get('mode')
        if mode in ('poll', 'cancel'):
            for lane, (key, _, future) in self.running.items():
                if key == token:
                    if mode == 'cancel':
                        self._cancel(lane)
                        return dict(ok=True)
                    if not future.done():
                        return dict(ok=True, pending=True)
                    self.running.pop(lane)
                    return future.result()
            if mode == 'cancel':
                return dict(ok=True)
            raise ValueError('Preview superseded')

        # Only a newer request for the same visible component supersedes it.
        # Keep the lane set finite: each owns a worker and temporary surfaces.
        if mode in ('scan_scale', 'scan_sample_neutral', 'scan_suggest_balance', 'scan_outputs'):
            lane = mode
        elif mode in ('scale', 'lab'):
            lane = 'alternatives'
        elif mode == 'current' and request.get('scan_preview'):
            role = request.get('scan_role')
            lane = 'scan_' + role if role in ('baseline', 'pinned') else 'scan_preview'
        elif mode == 'films':
            lane = 'films'
        elif mode == 'detail' and request.get('split'):
            lane = 'scan_loupe' if request.get('scan_role') == 'loupe' else 'inspection'
        elif mode in ('current', 'unassisted') and request.get('settled'):
            lane = 'refinement'
        else:
            raise ValueError('Only preview work may run in the background')
        if any(job[0] == token for job in self.running.values()):
            raise ValueError('Duplicate preview identifier')

        self._cancel(lane)
        if lane not in self.pools:
            self.pools[lane] = ThreadPoolExecutor(max_workers=1, thread_name_prefix=lane)
        snapshot = copy(self.desk)
        snapshot.sizes = self.desk.sizes.copy()
        snapshot.root = self.desk.root/lane
        snapshot.root.mkdir(exist_ok=True)
        stop = Event()

        def checkpoint():
            if stop.is_set():
                raise CancelledError('Preview superseded')

        job = self.pools[lane].submit(snapshot.execute, request, checkpoint=checkpoint)
        self.running[lane] = token, stop, job
        return dict(ok=True, pending=True)
