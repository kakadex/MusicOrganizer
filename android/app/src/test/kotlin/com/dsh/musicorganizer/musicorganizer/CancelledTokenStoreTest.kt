package com.dsh.musicorganizer.musicorganizer

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * [CancelledTokenStore] 的单元测试。
 *
 * ## 这个测试在防什么
 *
 * 2026-11-27 审查 T-19 记录的真实缺陷：取消令牌容器原来写成
 * 「超过 32 个就 `clear()`」，于是**仍在排队的任务令牌会被一起清掉**，
 * 用户表现是「点了取消，任务照样跑完」。
 *
 * 修法是改成按插入顺序淘汰（上限 256）。这个行为用真机很难验
 * （要凑齐 32+ 个在途任务），但用 JVM 单测几条就能钉死。
 */
class CancelledTokenStoreTest {

    @Test
    fun `标记后 isCancelled 为真，未标记为假`() {
        val store = CancelledTokenStore()
        assertFalse("刚建好时不该有任何令牌", store.isCancelled("t1"))

        store.mark("t1")
        assertTrue("标记过的令牌必须查得到", store.isCancelled("t1"))
        assertFalse("没标记过的令牌不该被误判", store.isCancelled("t2"))
    }

    @Test
    fun `重复标记同一令牌不会重复占位`() {
        val store = CancelledTokenStore()
        store.mark("t1")
        store.mark("t1")
        store.mark("t1")
        assertEquals("同一个令牌重复标记，只该占一个位置", 1, store.size())
    }

    @Test
    fun `forget 之后查不到`() {
        val store = CancelledTokenStore()
        store.mark("t1")
        assertTrue(store.isCancelled("t1"))

        store.forget("t1")
        assertFalse("forget 之后必须查不到", store.isCancelled("t1"))
        assertEquals(0, store.size())
    }

    @Test
    fun `forget 不存在的令牌不报错`() {
        val store = CancelledTokenStore()
        store.forget("never-marked")
        assertEquals(0, store.size())
    }

    /**
     * **核心回归用例**：容量满了以后只淘汰最老的，不能把全部清空。
     *
     * 这正是旧实现（>32 就 clear）的错误所在：它把在途任务的令牌一起抹了。
     */
    @Test
    fun `超过上限只淘汰最老的，不整体清空`() {
        val max = 4
        val store = CancelledTokenStore(maxSize = max)
        for (i in 1..max) {
            store.mark("t$i")
        }
        assertEquals(max, store.size())

        // 再塞一个，最老的 t1 应该被淘汰
        store.mark("t5")

        assertEquals("容量到顶后应保持在上限", max, store.size())
        assertFalse("最老的 t1 应被淘汰", store.isCancelled("t1"))
        assertTrue("较新的 t2 必须还在", store.isCancelled("t2"))
        assertTrue("刚插入的 t5 必须还在", store.isCancelled("t5"))
    }

    /**
     * 反证用例：**只要在途任务数没超过上限，它们的令牌一个都不能丢。**
     *
     * 这条直接对应 T-19 的用户可见症状。如果实现退回「>N 就 clear()」，
     * 这里会红。
     */
    @Test
    fun `在途任务数未超上限时令牌一个都不丢`() {
        val store = CancelledTokenStore(maxSize = 256)
        val tokens = (1..32).map { "batch-$it" }
        tokens.forEach { store.mark(it) }

        // 旧实现的上限是 32，第 33 个插入时会 clear() 掉全部。
        // 现在上限 256，32 个令牌必须全部还在。
        tokens.forEach { token ->
            assertTrue("令牌 $token 不该被清掉（这正是 T-19 的症状）", store.isCancelled(token))
        }
        assertEquals(32, store.size())
    }

    @Test
    fun `snapshot 按插入顺序返回`() {
        val store = CancelledTokenStore()
        store.mark("a")
        store.mark("b")
        store.mark("c")
        assertEquals(listOf("a", "b", "c"), store.snapshot())
    }

    @Test
    fun `上限必须为正数，否则构造就失败`() {
        val error = runCatching { CancelledTokenStore(maxSize = 0) }.exceptionOrNull()
        assertTrue("maxSize = 0 应当被拒绝", error is IllegalArgumentException)
    }

    @Test
    fun `并发标记不会丢令牌`() {
        val store = CancelledTokenStore(maxSize = 1000)
        val threads = (1..8).map { t ->
            Thread {
                for (i in 1..50) {
                    store.mark("t$t-$i")
                }
            }
        }
        threads.forEach { it.start() }
        threads.forEach { it.join() }

        assertEquals("8 个线程各标 50 个，共应有 400 个", 400, store.size())
    }
}
