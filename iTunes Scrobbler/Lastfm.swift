//
//  Lastfm.swift
//  iTunes Scrobbler
//
//  Created by Melchor Garau Madrigal on 7/1/18.
//  Copyright © 2018 Melchor Garau Madrigal. All rights reserved.
//
// https://www.last.fm/api/desktopauth
    /**
     Starts the desktop authentication method, it will open a browser to continue the
     authentication process. To end the process, call `endAuthentication(callback:)` when is
     done, or simply discard the whole process to cancel.
     */
    /**
     Ends the authentication flow and calls the callback when the last step is done. The callback
     receives two parameters: the user token (useful to store it anywhere) and the username.
     - Parameter callback: Block of code that will be called when the last step is completed.
     */
    /**
     Updates the "now playing" status with the song provided. The result will be returned in the
     callback. The first parameter of it is the parsed JSON returnted from last.fm and the second
     the status code of the request (200 is OK).
     - Parameter metadata: The song metadata to use in the update.
     - Parameter callback: When the response comes, it will be called.
     */
    /**
     Scrobbles the list of songs (items from database) and returns those that could be scrobbled.
     The maximum is 50 songs for call. It will fail if there's more than 50.
     - Parameter m: List of songs from database.
     - Parameter callback: Block of code that will be called when the songs have been scrobbled.
     */
    /**
     Makes a GET request to lastfm with the params as a dictionary (apiKey nor userToken not needed, method is mandatory)
     signing if required with the userToken (or session key). The response will be returned in the callback.
     - Parameters:
        - params: A dictionary with keys and values for the request.
        - requiresSignature: By default true, creates the signature for the request.
        - callback: The block of code that will be called when the response had arrived.
     */
                //In case of error, won't do anything. The app will retry after to do the same request
    /**
     Makes a POST request to lastfm with the params as a dictionary (apiKey nor userToken not needed, method is mandatory)
     signing always with the userToken (or session key). The response will be returned in the callback.
     - Parameters:
     - params: A dictionary with keys and values for the request.
     - callback: The block of code that will be called when the response had arrived.
     */
                //In case of error, won't do anything. The app will retry after to do the same request
    /**
     Calculates the signature for the parameters given.
     - Parameter params: The parameters of a request.
     - Returns: The MD5 in hex-string format of the parameters + secret.
     */
    /**
     Calculates the signature for the parameters given.
     - Parameter params: The parameters of a request.
     - Returns: The MD5 in hex-string format of the parameters + secret
     and the ordered pairs of parameters.
     */
    //https://stackoverflow.com/questions/32163848/how-to-convert-string-to-md5-hash-using-ios-swift
    //https://stackoverflow.com/questions/25761344/how-to-hash-nsstring-with-sha1-in-swift/25762128#25762128 (Swift 5 answer)
