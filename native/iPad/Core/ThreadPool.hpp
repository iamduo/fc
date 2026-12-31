#pragma once

#include <algorithm>
#include <condition_variable>
#include <cstdint>
#include <deque>
#include <mutex>
#include <thread>
#include <type_traits>
#include <vector>

#ifdef __APPLE__
#include <dispatch/dispatch.h>
#endif

namespace pad {

#ifdef __APPLE__

template <typename Fn>
inline void parallelFor(int n, int threshold, Fn &&fn) {
    if (n <= 0) return;
    int workers = std::min<int>(
        std::min(10u, std::max(1u, std::thread::hardware_concurrency())),
        std::max(1, n / std::max(1, threshold)));
    if (workers <= 1) {
        fn(0, n);
        return;
    }
    auto task = [&](size_t i) {
        int begin = int(int64_t(n) * int64_t(i) / workers);
        int end = int(int64_t(n) * int64_t(i + 1) / workers);
        fn(begin, end);
    };
    dispatch_apply_f(size_t(workers), DISPATCH_APPLY_AUTO, &task,
                     [](void *ctx, size_t i) { (*static_cast<decltype(task) *>(ctx))(i); });
}

#else

class PersistentThreadPool {
public:
    static PersistentThreadPool &shared() {
        // Intentionally leaked singleton so process teardown on Android never
        // blocks or races with JVM shutdown.
        static PersistentThreadPool *instance = new PersistentThreadPool();
        return *instance;
    }

    template <typename Fn>
    void run(int n, int threshold, Fn &&fn) {
        if (n <= 0) return;
        int workers = std::min(maxWorkers_, std::max(1, n / std::max(1, threshold)));
        if (workers <= 1 || inWorker()) {
            fn(0, n);
            return;
        }

        Batch batch;
        batch.ctx = static_cast<void *>(&fn);
        batch.invoke = [](void *p, int begin, int end) {
            (*static_cast<std::remove_reference_t<Fn> *>(p))(begin, end);
        };
        batch.n = n;
        batch.workers = workers;
        batch.nextChunk = 0;
        batch.remaining = workers;

        {
            std::lock_guard<std::mutex> lk(queueMtx_);
            batches_.push_back(&batch);
        }
        queueCv_.notify_all();

        // Calling thread claims chunks from its own batch until none remain.
        while (true) {
            int chunk = -1;
            {
                std::lock_guard<std::mutex> lk(queueMtx_);
                if (batch.nextChunk < batch.workers) {
                    chunk = batch.nextChunk++;
                    if (batch.nextChunk >= batch.workers) {
                        removeBatchLocked(&batch);
                    }
                }
            }
            if (chunk < 0) break;
            executeChunk(&batch, chunk);
        }

        // Wait until every worker executing a chunk of this batch completes.
        std::unique_lock<std::mutex> lk(batch.doneMtx);
        batch.doneCv.wait(lk, [&] { return batch.remaining == 0; });
    }

private:
    struct Batch {
        void (*invoke)(void *, int, int) = nullptr;
        void *ctx = nullptr;
        int n = 0;
        int workers = 1;
        int nextChunk = 0;       // Protected by queueMtx_
        int remaining = 0;       // Protected by doneMtx
        std::mutex doneMtx;
        std::condition_variable doneCv;
    };

    static bool &inWorker() {
        static thread_local bool flag = false;
        return flag;
    }

    void removeBatchLocked(Batch *target) {
        for (auto it = batches_.begin(); it != batches_.end(); ++it) {
            if (*it == target) {
                batches_.erase(it);
                return;
            }
        }
    }

    static void executeChunk(Batch *b, int chunk) {
        int begin = int(int64_t(b->n) * int64_t(chunk) / b->workers);
        int end = int(int64_t(b->n) * int64_t(chunk + 1) / b->workers);
        b->invoke(b->ctx, begin, end);
        std::lock_guard<std::mutex> lk(b->doneMtx);
        if (--b->remaining == 0) {
            b->doneCv.notify_one();
        }
    }

    PersistentThreadPool() {
        unsigned hw = std::thread::hardware_concurrency();
        maxWorkers_ = int(std::min(8u, std::max(1u, hw)));
        int bg = maxWorkers_ - 1;
        threads_.reserve(size_t(bg));
        for (int i = 0; i < bg; ++i) {
            threads_.emplace_back([this] { workerLoop(); });
        }
    }

    void workerLoop() {
        inWorker() = true;
        while (true) {
            Batch *b = nullptr;
            int chunk = -1;
            {
                std::unique_lock<std::mutex> lk(queueMtx_);
                queueCv_.wait(lk, [this] { return !batches_.empty(); });
                b = batches_.front();
                chunk = b->nextChunk++;
                if (b->nextChunk >= b->workers) {
                    batches_.pop_front();
                }
            }
            executeChunk(b, chunk);
        }
    }

    int maxWorkers_ = 1;
    std::mutex queueMtx_;
    std::condition_variable queueCv_;
    std::deque<Batch *> batches_;
    std::vector<std::thread> threads_;
};

template <typename Fn>
inline void parallelFor(int n, int threshold, Fn &&fn) {
    PersistentThreadPool::shared().run(n, threshold, std::forward<Fn>(fn));
}

#endif

} // namespace pad
