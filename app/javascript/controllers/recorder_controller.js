import { Controller } from "@hotwired/stimulus"

// Records the screen or camera with MediaRecorder and uploads while recording,
// Loom-style. The video goes straight to S3 as a multipart upload; Rails
// (RecordingsController) only opens the upload, signs each part, and finishes
// it. Every part but the last must be at least partSize (S3's 5 MB floor), so
// recorded data is buffered until there is enough for a part.
export default class extends Controller {
  static targets = ["preview", "source", "startButton", "stopButton", "cancelButton", "status"]
  static values = { createUrl: String, partSize: Number }

  // Browsers differ: Chrome and Firefox record WebM, Safari MP4.
  static MIME_TYPES = ["video/webm;codecs=vp9,opus", "video/webm;codecs=vp8,opus", "video/webm", "video/mp4"]
  static TIMESLICE_MS = 1000
  static PUT_ATTEMPTS = 3

  disconnect() {
    this.#releaseStream()
  }

  async start() {
    try {
      this.stream = await this.#captureStream()
    } catch (error) {
      return this.#say(`Couldn't start: ${error.message}`)
    }

    const mimeType = this.constructor.MIME_TYPES.find((type) => MediaRecorder.isTypeSupported(type))
    if (!mimeType) {
      this.#releaseStream()
      return this.#say("This browser can't record video.")
    }

    try {
      const { id } = await this.#json("POST", this.createUrlValue, { content_type: mimeType })
      this.recordingUrl = `${this.createUrlValue}/${id}`
    } catch (error) {
      this.#releaseStream()
      return this.#say(`Couldn't start: ${error.message}`)
    }

    this.buffer = []
    this.bufferedBytes = 0
    this.nextPart = 1
    this.partsUploaded = 0
    this.uploads = Promise.resolve()
    this.failed = null

    this.previewTarget.srcObject = this.stream
    this.recorder = new MediaRecorder(this.stream, { mimeType })
    this.recorder.addEventListener("dataavailable", (event) => this.#collect(event.data))
    this.stopped = new Promise((resolve) => this.recorder.addEventListener("stop", resolve, { once: true }))
    // Ending the share from the browser's own "Stop sharing" bar stops recording too.
    this.stream.getVideoTracks()[0].addEventListener("ended", () => this.stop(), { once: true })
    this.recorder.start(this.constructor.TIMESLICE_MS)

    this.startedAt = Date.now()
    this.ticker = setInterval(() => this.#showProgress(), 1000)
    window.addEventListener("beforeunload", this.#warnBeforeLeaving)
    this.#showButtons({ recording: true })
    this.#showProgress()
  }

  async stop() {
    if (!this.recorder || this.recorder.state === "inactive") return

    this.recorder.stop()
    await this.stopped // the last dataavailable fires before stop
    this.#releaseStream()
    this.#showButtons({ recording: false, busy: true })
    this.#say("Finishing upload…")

    // Whatever is left is the last part, which may be under the 5 MB floor.
    if (this.bufferedBytes > 0) this.#queuePart()

    try {
      await this.uploads
      if (this.failed) throw this.failed
      const { url } = await this.#json("POST", `${this.recordingUrl}/complete`)
      this.#finished()
      window.Turbo ? window.Turbo.visit(url) : (window.location.href = url)
    } catch (error) {
      this.#finished()
      this.#say(`Upload failed: ${error.message}`)
      this.#showButtons({ recording: false })
    }
  }

  async cancel() {
    if (this.recorder && this.recorder.state !== "inactive") {
      this.recorder.stop()
      await this.stopped
    }
    this.#releaseStream()
    this.#finished()
    this.buffer = []
    this.bufferedBytes = 0
    if (this.recordingUrl) await this.#json("DELETE", this.recordingUrl).catch(() => {})
    this.recordingUrl = null
    this.#showButtons({ recording: false })
    this.#say("Recording discarded.")
  }

  // --- capture ---

  async #captureStream() {
    const source = this.sourceTargets.find((input) => input.checked)?.value || "screen"
    if (source === "camera") {
      return navigator.mediaDevices.getUserMedia({ video: true, audio: true })
    }

    const screen = await navigator.mediaDevices.getDisplayMedia({ video: true, audio: true })
    const mic = await navigator.mediaDevices.getUserMedia({ audio: true }).catch(() => null)
    const audioTracks = [...screen.getAudioTracks(), ...(mic ? mic.getAudioTracks() : [])]
    this.extraStreams = mic ? [mic] : []

    // MediaRecorder records only one audio track, so tab audio and the mic are
    // mixed into one when there are both.
    if (audioTracks.length < 2) return new MediaStream([...screen.getVideoTracks(), ...audioTracks])

    this.audioContext = new AudioContext()
    const mixed = this.audioContext.createMediaStreamDestination()
    audioTracks.forEach((track) => this.audioContext.createMediaStreamSource(new MediaStream([track])).connect(mixed))
    this.extraStreams.push(screen)
    return new MediaStream([...screen.getVideoTracks(), ...mixed.stream.getAudioTracks()])
  }

  #releaseStream() {
    ;[this.stream, ...(this.extraStreams || [])].forEach((stream) => stream?.getTracks().forEach((track) => track.stop()))
    this.audioContext?.close()
    this.audioContext = null
    this.extraStreams = []
    if (this.hasPreviewTarget) this.previewTarget.srcObject = null
  }

  // --- upload ---

  #collect(blob) {
    if (!blob || blob.size === 0) return
    this.buffer.push(blob)
    this.bufferedBytes += blob.size
    if (this.bufferedBytes >= this.partSizeValue) this.#queuePart()
  }

  // Parts upload one after another, in order, while recording carries on.
  #queuePart() {
    const partNumber = this.nextPart++
    const body = new Blob(this.buffer, { type: this.recorder.mimeType })
    this.buffer = []
    this.bufferedBytes = 0
    this.uploads = this.uploads.then(() => this.#uploadPart(partNumber, body)).catch((error) => {
      this.failed ||= error
    })
  }

  async #uploadPart(partNumber, body) {
    if (this.failed) return

    for (let attempt = 1; attempt <= this.constructor.PUT_ATTEMPTS; attempt++) {
      try {
        // A fresh signature per attempt: they expire after a few minutes.
        const { url } = await this.#json("POST", `${this.recordingUrl}/parts`, { part_number: partNumber })
        const response = await fetch(url, { method: "PUT", body })
        if (!response.ok) throw new Error(`storage answered ${response.status}`)
        this.partsUploaded++
        return
      } catch (error) {
        if (attempt === this.constructor.PUT_ATTEMPTS) throw error
        await new Promise((resolve) => setTimeout(resolve, 1000 * attempt))
      }
    }
  }

  async #json(method, url, body) {
    const response = await fetch(url, {
      method,
      headers: {
        "Content-Type": "application/json",
        Accept: "application/json",
        "X-CSRF-Token": document.querySelector("meta[name=csrf-token]")?.content,
      },
      body: body ? JSON.stringify(body) : undefined,
    })
    if (!response.ok) {
      const details = await response.json().catch(() => ({}))
      throw new Error(details.error || `server answered ${response.status}`)
    }
    return response.status === 204 ? {} : response.json()
  }

  // --- page state ---

  #warnBeforeLeaving = (event) => {
    event.preventDefault()
    event.returnValue = ""
  }

  #finished() {
    clearInterval(this.ticker)
    window.removeEventListener("beforeunload", this.#warnBeforeLeaving)
  }

  #showProgress() {
    const seconds = Math.floor((Date.now() - this.startedAt) / 1000)
    const clock = `${Math.floor(seconds / 60)}:${String(seconds % 60).padStart(2, "0")}`
    this.#say(`Recording ${clock} · ${this.partsUploaded} part${this.partsUploaded === 1 ? "" : "s"} uploaded`)
  }

  #showButtons({ recording, busy = false }) {
    this.startButtonTarget.hidden = recording || busy
    this.stopButtonTarget.hidden = !recording
    this.cancelButtonTarget.hidden = !recording
    this.sourceTargets.forEach((input) => (input.disabled = recording || busy))
  }

  #say(message) {
    this.statusTarget.textContent = message
  }
}
