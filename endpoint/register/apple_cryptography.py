#!/usr/bin/env python

import json
import logging
import os
import sys

from endpoint import mh_config
from .pypush_gsa_icloud import icloud_login_mobileme

logger = logging.getLogger()


def getAuth(regenerate=False):
    if os.path.exists(mh_config.getConfigFile()) and not regenerate:
        with open(mh_config.getConfigFile(), "r") as f:
            j = json.load(f)
    else:
        logger.info('Trying to login')
        mobileme = icloud_login_mobileme(
            username=mh_config.getUser(), password=mh_config.getPass())

        status = mobileme['delegates']['com.apple.mobileme']['status']
        if status == 0:
            j = {'dsid': mobileme['dsid'], 'searchPartyToken': mobileme['delegates']
                 ['com.apple.mobileme']['service-data']['tokens']['searchPartyToken']}
            with open(mh_config.getConfigFile(), "w") as f:
                json.dump(j, f)
        else:
            msg = mobileme['delegates']['com.apple.mobileme']['status-message']
            logger.error('Invalid status: ' + str(status))
            logger.error('Error message: ' + msg)
            if 'blocking' in msg:
                logger.error(
                    'It seems your account score is not high enough. Log in to https://appleid.apple.com/ and add your credit card (nothing will be charged) or additional data to increase it.')
            logger.error('Unable to proceed, program will be terminated.')

            sys.exit()
    return (j['dsid'], j['searchPartyToken'])


def registerDevice():

    logger.info(f'Trying to register new device.')
    getAuth(regenerate=True)
