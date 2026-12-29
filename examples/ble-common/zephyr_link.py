# The radio of the Bluetooth examples (ble-*) on native_sim, in Bumble
# (google/bumble): two simulated LE controllers on one link. The first is
# served over HCI on a TCP port, for Zephyr's HCI driver on native_sim
# (--bt-dev=127.0.0.1:<port>); the second is for the example's peer.py,
# which makes a Bumble device on it. tools/check-native-sim.sh puts this
# directory on PYTHONPATH.

import bumble.logging
from bumble.controller import Controller
from bumble.hci import LeFeatureMask
from bumble.link import LocalLink
from bumble.transport import open_transport


async def open_zephyr_link(port: int) -> Controller:
    """Serves Zephyr's controller on port; returns the peer's controller."""
    # BUMBLE_LOGLEVEL=DEBUG logs every HCI packet (default: WARNING).
    bumble.logging.setup_basic_logging('WARNING')
    link = LocalLink()
    transport = await open_transport(f'tcp-server:127.0.0.1:{port}')
    zephyr = Controller('zephyr', host_source=transport.source, host_sink=transport.sink, link=link)
    # Bumble 0.0.236's controller reports advertisements as extended reports
    # whenever it has the feature LE Extended Advertising, also to a host
    # that scans with the legacy commands, as Zephyr does by default
    # (without CONFIG_BT_EXT_ADV); Zephyr has not enabled those events and
    # drops them. Without the feature it sends the legacy reports, as a
    # controller without it does.
    # It also has the features LE 2M PHY and LE Coded PHY, but no handler of
    # LE Set PHY, which Zephyr sends after connecting when it sees them
    # (CONFIG_BT_AUTO_PHY_UPDATE); its answer to a command it does not know
    # is lost for a command that is answered with a Command Status, so
    # Zephyr waits 10 s and stops on an assert.
    zephyr.le_features &= ~(
        LeFeatureMask.LE_EXTENDED_ADVERTISING
        | LeFeatureMask.LE_2M_PHY
        | LeFeatureMask.LE_CODED_PHY
    )
    return Controller('peer', link=link)
