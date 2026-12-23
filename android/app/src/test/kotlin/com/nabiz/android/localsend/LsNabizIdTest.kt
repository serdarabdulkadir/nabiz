package com.nabiz.android.localsend

import com.nabiz.android.peer.LinkPhase
import com.nabiz.android.peer.LinkState
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class LsNabizIdTest {
    private fun dev(fp: String, alias: String, ip: String, nid: String? = null) =
        LsDevice(LsInfo(alias, fp, nabizId = nid), ip, 0L)

    @Test fun nabizIdRoundTrip() {
        val i = LsInfo("Tel", "fp1", nabizId = "dev-1")
        val (back, _) = LsJson.decodeInfoText(LsJson.encodeInfo(i, true))
        assertEquals("dev-1", back.nabizId)
        assertNull(LsJson.decodeInfoText(LsJson.encodeInfo(LsInfo("Tel", "fp1"))).first.nabizId)
    }

    @Test fun hidesPeerByNabizId() {
        val all = listOf(dev("a", "Mac", "10.0.0.5", "mac-1"), dev("b", "Baska", "10.0.0.6", "x"), dev("c", "Resmi", "10.0.0.7"))
        assertEquals(listOf("b", "c"), LsVisible.filter(all, LsPeer("mac-1", "10.0.0.5", "Mac")).map { it.id })
    }

    @Test fun showsAllWithoutSession() {
        val all = listOf(dev("a", "Mac", "10.0.0.5", "mac-1"))
        assertEquals(1, LsVisible.filter(all, null).size)
        assertEquals(1, LsVisible.filter(all, LinkState(phase = LinkPhase.SEARCHING, peerId = "mac-1").lsPeer()).size)
    }

    @Test fun fallsBackToIpAndAliasWithoutNabizId() {
        val all = listOf(dev("a", "Mac", "10.0.0.5"), dev("b", "Mac", "10.0.0.9"), dev("c", "Diger", "10.0.0.5"))
        assertEquals(listOf("b", "c"), LsVisible.filter(all, LsPeer("mac-1", "10.0.0.5", "Mac")).map { it.id })
    }
}
