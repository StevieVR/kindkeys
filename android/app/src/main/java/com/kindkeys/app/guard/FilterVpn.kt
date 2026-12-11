package com.kindkeys.app.guard

import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.net.VpnService
import android.os.Build
import android.os.ParcelFileDescriptor
import com.kindkeys.app.data.Prefs
import com.kindkeys.app.data.Rules
import com.kindkeys.app.ui.MainActivity
import java.io.FileInputStream
import java.io.FileOutputStream
import java.io.IOException
import java.net.DatagramPacket
import java.net.DatagramSocket
import java.net.InetAddress
import java.net.SocketTimeoutException
import java.util.concurrent.Executors

/**
 * ReThink's website filter, for every app and browser on the phone. Android only lets an app see website names
 * through a VPN, so this is one, on the phone itself: it carries only website-name lookups (DNS), never the
 * websites or anything else, and answers them by the family's rules (see [Dns]). Nothing goes to ReThink.
 */
class FilterVpn : VpnService() {
    private var tun: ParcelFileDescriptor? = null
    private var reader: Thread? = null
    private val pool = Executors.newFixedThreadPool(4)
    @Volatile private var rules: Rules? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == STOP) {
            stop()
            stopSelf()
            return START_NOT_STICKY
        }
        rules = Prefs(this).rules
        if (tun == null) start()
        return START_STICKY
    }

    private fun start() {
        val b = Builder()
            .setSession("ReThink website filter")
            .addAddress(ADDRESS, 32)
            .addDnsServer(DNS)
            .addRoute(DNS, 32) // only lookups sent to the filter come through it; all other traffic goes as normal
            .setMtu(4096)
            .setBlocking(true)
            .setConfigureIntent(PendingIntent.getActivity(this, 7, Intent(this, MainActivity::class.java), PendingIntent.FLAG_IMMUTABLE))
        runCatching { b.addDisallowedApplication(packageName) }
        if (Build.VERSION.SDK_INT >= 29) b.setMetered(false)
        val fd = runCatching { b.establish() }.getOrNull() ?: return stopSelf() // not allowed (any more)
        tun = fd
        running = true
        reader = Thread({ loop(fd) }, "rethink-filter").apply { isDaemon = true; start() }
    }

    private fun loop(fd: ParcelFileDescriptor) {
        val input = FileInputStream(fd.fileDescriptor)
        val output = FileOutputStream(fd.fileDescriptor)
        val buf = ByteArray(4096)
        while (!Thread.currentThread().isInterrupted) {
            val n = try { input.read(buf) } catch (e: IOException) { break }
            if (n < 0) break
            if (n == 0) continue
            val packet = buf.copyOf(n)
            pool.execute {
                val reply = runCatching { answer(packet) }.getOrNull() ?: return@execute
                runCatching { synchronized(output) { output.write(reply) } }
            }
        }
    }

    /** The reply packet for a lookup packet the phone sent to the filter, or null to drop it. */
    private fun answer(p: ByteArray): ByteArray? {
        if (p.size < 28 || p[0].toInt() shr 4 != 4 || p[9].toInt() != 17) return null // IPv4 and UDP only
        val ihl = (p[0].toInt() and 0x0f) * 4
        val total = minOf(p.size, Dns.u16(p, 2))
        if (total < ihl + 8 || Dns.u16(p, ihl + 2) != 53) return null
        val query = p.copyOfRange(ihl + 8, total)
        val r = rules ?: return null
        val dns = Dns.answer(query, r) { upstream(it, r) } ?: return null
        return udp(p.copyOfRange(16, 20), p.copyOfRange(12, 16), 53, Dns.u16(p, ihl), dns)
    }

    /** Asks the DNS service; Cloudflare's family one when adult websites are blocked. */
    private fun upstream(q: ByteArray, r: Rules): ByteArray? {
        val servers = if (r.blockAdult) FAMILY_DNS else PLAIN_DNS
        for (s in servers) {
            try {
                DatagramSocket().use { sock ->
                    protect(sock)
                    sock.soTimeout = 3000
                    sock.send(DatagramPacket(q, q.size, InetAddress.getByName(s), 53))
                    val buf = ByteArray(4096)
                    val pk = DatagramPacket(buf, buf.size)
                    sock.receive(pk)
                    if (pk.length >= 12 && Dns.u16(buf, 0) == Dns.u16(q, 0)) return buf.copyOf(pk.length)
                }
            } catch (e: SocketTimeoutException) {
                continue
            } catch (e: IOException) {
                continue
            }
        }
        return null
    }

    private fun stop() {
        running = false
        reader?.interrupt()
        reader = null
        runCatching { tun?.close() }
        tun = null
    }

    override fun onRevoke() {
        stop()
        super.onRevoke()
    }

    override fun onDestroy() {
        stop()
        pool.shutdownNow()
        super.onDestroy()
    }

    companion object {
        private const val ADDRESS = "10.111.222.1"
        private const val DNS = "10.111.222.2"
        private const val STOP = "com.kindkeys.app.STOP_FILTER"
        private val FAMILY_DNS = listOf("1.1.1.3", "1.0.0.3")
        private val PLAIN_DNS = listOf("1.1.1.1", "1.0.0.1")

        @Volatile var running = false
            private set

        /** Do this child's rules need the filter? */
        fun wanted(r: Rules) = r.blockAdult || r.safeSearch || r.blockedSites.isNotEmpty()

        /** Has the child allowed it, in Android's VPN prompt? (Only one app's VPN can be allowed at a time.) */
        fun allowed(c: Context) = runCatching { VpnService.prepare(c) == null }.getOrDefault(false)

        /** Starts the filter, or gives it new rules, or stops it, to match the family's rules. */
        fun ensure(c: Context) {
            val prefs = Prefs(c)
            if (prefs.isLinkedChild && wanted(prefs.rules) && allowed(c)) runCatching { c.startService(Intent(c, FilterVpn::class.java)) }
            else if (running) runCatching { c.startService(Intent(c, FilterVpn::class.java).setAction(STOP)) }
        }

        /** An IPv4 UDP packet from [src]:[srcPort] to [dst]:[dstPort]. */
        fun udp(src: ByteArray, dst: ByteArray, srcPort: Int, dstPort: Int, payload: ByteArray): ByteArray {
            val total = 28 + payload.size
            val p = ByteArray(total)
            p[0] = 0x45; p[2] = (total ushr 8).toByte(); p[3] = total.toByte()
            p[6] = 0x40 // don't fragment
            p[8] = 64; p[9] = 17
            src.copyInto(p, 12); dst.copyInto(p, 16)
            var sum = 0
            for (i in 0 until 20 step 2) sum += Dns.u16(p, i)
            while (sum ushr 16 != 0) sum = (sum and 0xffff) + (sum ushr 16)
            val check = sum.inv() and 0xffff
            p[10] = (check ushr 8).toByte(); p[11] = check.toByte()
            p[20] = (srcPort ushr 8).toByte(); p[21] = srcPort.toByte()
            p[22] = (dstPort ushr 8).toByte(); p[23] = dstPort.toByte()
            val len = 8 + payload.size
            p[24] = (len ushr 8).toByte(); p[25] = len.toByte()
            // UDP checksum 0: none, which IPv4 allows.
            payload.copyInto(p, 28)
            return p
        }
    }
}
