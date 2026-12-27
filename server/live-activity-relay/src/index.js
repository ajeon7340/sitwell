import { createRelay } from './relay.js'

const handle = createRelay()

export default { fetch: (request, env) => handle(request, env) }
